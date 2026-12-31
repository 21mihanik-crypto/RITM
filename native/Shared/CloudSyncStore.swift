import Foundation

/// State-based per-field CRDT. Each installation owns ONE cloud file, never overwrites
/// another device's file, and retains tombstones. Logical time is independent of wall clocks.
struct CloudReplica: Codable, Equatable {
    struct Stamp: Codable, Equatable, Comparable {
        var counter: Int64
        var actor: String
        static func < (a: Stamp, b: Stamp) -> Bool {
            a.counter == b.counter ? a.actor < b.actor : a.counter < b.counter
        }
    }
    struct HabitRecord: Codable, Equatable {
        var habit: StateStore.Habit?
        var stamp: Stamp
        var birth: Stamp
        var ordinal: Int
        var deleted: Stamp?
    }
    struct MarkRecord: Codable, Equatable {
        var value: Int // zero is an explicit tombstone
        var stamp: Stamp
    }

    static let schema = 1
    static let byteLimit = 18_000_000
    let schemaVersion: Int
    let deviceID: String
    private(set) var clock: Int64
    private(set) var habits: [String: HabitRecord]
    private(set) var marks: [String: [String: MarkRecord]]

    init(deviceID: String = UUID().uuidString.lowercased()) {
        schemaVersion = Self.schema
        self.deviceID = deviceID
        clock = 0
        habits = [:]
        marks = [:]
    }
    private static func problem(_ message: String) -> StateStore.Failure { StateStore.Failure(503, message) }
    static func validDevice(_ s: String) -> Bool { UUID(uuidString: s) != nil && s == s.lowercased() }
    private func valid(_ stamp: Stamp) -> Bool {
        stamp.counter > 0 && stamp.counter <= clock && Self.validDevice(stamp.actor)
    }

    /// Validate even hidden records; never let malformed cloud files poison the local journal.
    func validate() throws {
        guard schemaVersion == Self.schema, Self.validDevice(deviceID), clock >= 0, clock < Int64.max - 1,
              habits.count <= 3_000, marks.count <= 3_000 else { throw Self.problem("Файл синхронизации имеет неизвестный формат.") }
        var count = 0
        for (id, record) in habits {
            guard StateStore.validID(id), valid(record.stamp), valid(record.birth), record.birth <= record.stamp,
                  (0...3_000).contains(record.ordinal),
                  record.deleted.map({ valid($0) && $0 <= record.stamp }) ?? true else { throw Self.problem("Повреждена запись привычки в папке синхронизации.") }
            if let h = record.habit {
                guard h.id == id, (try StateStore.validate(h)) == h, record.deleted.map({ $0 < record.stamp }) ?? true else { throw Self.problem("Повреждена привычка в папке синхронизации.") }
            } else if record.deleted != record.stamp { throw Self.problem("Отсутствует отметка удаления.") }
        }
        for (id, days) in marks {
            guard StateStore.validID(id), habits[id] != nil else { throw Self.problem("Повреждены отметки в папке синхронизации.") }
            for (date, record) in days {
                count += 1
                guard count <= 135_000, StateStore.validDate(date), valid(record.stamp), (0...1_000_000).contains(record.value) else {
                    throw Self.problem("Повреждены или переполнены отметки в папке синхронизации.")
                }
            }
        }
    }

    /// Apply local UI changes atomically to the versioned view. Replace/clear creates
    /// tombstones for known records; remote records not yet observed are not erased.
    mutating func recordChanges(from: StateStore.Contents, to: StateStore.Contents) throws {
        let before = try StateStore.validated(from), after = try StateStore.validated(to)
        guard before != after else { return }
        guard clock < Int64.max - 2 else { throw Self.problem("Переполнен счётчик синхронизации.") }
        var candidate = self
        candidate.clock += 1
        let stamp = Stamp(counter: candidate.clock, actor: deviceID)
        let previous = Dictionary(uniqueKeysWithValues: before.habits.map { ($0.id, $0) })
        let later = Dictionary(uniqueKeysWithValues: after.habits.map { ($0.id, $0) })
        for (i, h) in after.habits.enumerated() where previous[h.id] != h {
            let old = candidate.habits[h.id]
            // Restore/re-add keeps deletion watermark to prevent old marks from reappearing.
            let living = old?.habit != nil
            candidate.habits[h.id] = HabitRecord(habit: h, stamp: stamp, birth: living ? old!.birth : stamp,
                                                  ordinal: living ? old!.ordinal : i, deleted: old?.deleted)
        }
        for h in before.habits where later[h.id] == nil {
            let old = candidate.habits[h.id]
            candidate.habits[h.id] = HabitRecord(habit: nil, stamp: stamp, birth: old?.birth ?? stamp,
                                                  ordinal: old?.ordinal ?? 0, deleted: stamp)
        }
        for id in Set(before.logs.keys).union(after.logs.keys) {
            let a = before.logs[id] ?? [:], b = after.logs[id] ?? [:]
            for day in Set(a.keys).union(b.keys) where a[day] != b[day] {
                candidate.marks[id, default: [:]][day] = MarkRecord(value: b[day] ?? 0, stamp: stamp)
            }
        }
        try candidate.validate()
        guard try JSONEncoder().encode(candidate).count <= Self.byteLimit else { throw Self.problem("Дневник синхронизации переполнен. Сделай резервную копию.") }
        self = candidate
    }

    mutating func merge(_ other: CloudReplica) throws {
        try other.validate()
        var candidate = self
        candidate.clock = max(clock, other.clock)
        for (id, remote) in other.habits {
            guard var local = candidate.habits[id] else { candidate.habits[id] = remote; continue }
            // Equal stamps should describe exactly one operation. Conflicting reused actors
            // (for example a cloned installation) are a detectable error, not silent corruption.
            if local.stamp == remote.stamp && (local.habit != remote.habit || local.birth != remote.birth || local.ordinal != remote.ordinal) { throw Self.problem("Обнаружены конфликтующие копии одного устройства.") }
            let deletion = [local.deleted, remote.deleted].compactMap { $0 }.max()
            if local.stamp < remote.stamp { local = remote }
            local.deleted = deletion
            candidate.habits[id] = local
        }
        for (id, days) in other.marks {
            for (day, remote) in days {
                if let local = candidate.marks[id]?[day] {
                    if local.stamp == remote.stamp && local.value != remote.value { throw Self.problem("Обнаружены конфликтующие отметки одного устройства.") }
                    if local.stamp >= remote.stamp { continue }
                }
                candidate.marks[id, default: [:]][day] = remote
            }
        }
        try candidate.validate()
        guard try JSONEncoder().encode(candidate).count <= Self.byteLimit else { throw Self.problem("Дневник синхронизации переполнен. Сделай резервную копию.") }
        _ = try candidate.materialized()
        self = candidate
    }

    func materialized() throws -> StateStore.Contents {
        let ordered = habits.values.filter { $0.habit != nil }.sorted {
            if $0.birth != $1.birth { return $0.birth < $1.birth }
            if $0.ordinal != $1.ordinal { return $0.ordinal < $1.ordinal }
            return $0.habit!.id < $1.habit!.id
        }
        let visible = ordered.compactMap { $0.habit }
        var log: [String: [String: Int]] = [:]
        for h in visible {
            let deletion = habits[h.id]?.deleted
            for (day, mark) in marks[h.id] ?? [:]
                where mark.value > 0 && (deletion.map { $0 < mark.stamp } ?? true) {
                log[h.id, default: [:]][day] = mark.value
            }
        }
        return try StateStore.validated(StateStore.Contents(habits: visible, logs: log))
    }
}

/// Coordination protects file-provider transactions on the local device only.
/// Distributed concurrency safety is from the unique per-device files + CRDT, NOT a filesystem lock.
enum CloudReplicaFiles {
    struct Batch { var replicas: [CloudReplica]; var own: CloudReplica?; var pending: Bool; var folder: URL }
    enum Transfer: Error { case unavailable }
    private static let manager = FileManager.default
    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
    private static let maximumPeers = 24
    private static let totalBytesLimit = 48_000_000
    private static func fileName(_ id: String) -> String { "device-" + id + ".json" }
    private static func actorFromName(_ name: String) -> String? {
        guard name.hasPrefix("device-"), name.hasSuffix(".json"), name.count >= 48 else { return nil }
        let actor = String(name.dropFirst(7).prefix(36))
        return CloudReplica.validDevice(actor) ? actor : nil
    }
    private static func coordinated<T>(_ url: URL, write: Bool = false, _ action: (URL) throws -> T) throws -> T {
        var failure: NSError?, result: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        if write {
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &failure) { target in result = Result { try action(target) } }
        } else {
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { target in result = Result { try action(target) } }
        }
        if let failure { throw failure }
        guard let result else { throw Transfer.unavailable }
        return try result.get()
    }
    private static func read(_ file: URL, actor: String) throws -> CloudReplica {
        let values = try file.resourceValues(forKeys: keys)
        try requestDownloadIfNeeded(file, values: values)
        return try coordinated(file) { url in try readDirect(url, actor: actor) }
    }
    private static func requestDownloadIfNeeded(_ url: URL, values: URLResourceValues) throws {
        // Ask the provider for a currently unavailable version before coordinating the read.
        if values.isUbiquitousItem == true, let status = values.ubiquitousItemDownloadingStatus, status != .current {
            try? manager.startDownloadingUbiquitousItem(at: url)
            throw Transfer.unavailable
        }
    }
    private static func readDirect(_ url: URL, actor: String) throws -> CloudReplica {
        let values = try url.resourceValues(forKeys: keys)
        try requestDownloadIfNeeded(url, values: values)
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= CloudReplica.byteLimit else { throw StateStore.Failure(503, "Недопустимый размер или тип файла синхронизации.") }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= CloudReplica.byteLimit else { throw StateStore.Failure(503, "Файл синхронизации слишком большой.") }
        let replica = try JSONDecoder().decode(CloudReplica.self, from: data)
        guard replica.deviceID == actor else { throw StateStore.Failure(503, "Файл относится к другой копии устройства.") }
        try replica.validate()
        return replica
    }
    static func load(directory: URL, deviceID: String) throws -> Batch {
        let folder = directory.appendingPathComponent("Ritm-Sync-v1", isDirectory: true)
        if !manager.fileExists(atPath: folder.path) {
            // Two devices may independently create the same named subfolder; creation is idempotent.
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        }
        let meta = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard meta.isDirectory == true, meta.isSymbolicLink != true else { throw StateStore.Failure(503, "Папка синхронизации недоступна.") }
        let urls = try coordinated(folder) { try manager.contentsOfDirectory(at: $0, includingPropertiesForKeys: Array(keys), options: []) }
        var batch = Batch(replicas: [], own: nil, pending: false, folder: folder)
        var totalBytes = 0
        func checkedRead(_ url: URL, actor: String) throws -> CloudReplica {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalBytes += size
                guard totalBytes <= totalBytesLimit else { throw StateStore.Failure(503, "Слишком большой общий объём файлов синхронизации.") }
            }
            return try read(url, actor: actor)
        }
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let original = String(name.dropFirst().dropLast(".icloud".count))
                if actorFromName(original) != nil {
                    try? manager.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(original))
                    batch.pending = true
                }
                continue
            }
            guard let actor = actorFromName(name) else { continue }
            guard batch.replicas.count < maximumPeers else { throw StateStore.Failure(503, "В папке слишком много копий устройств.") }
            do {
                let replica = try checkedRead(url, actor: actor)
                batch.replicas.append(replica)
                if name == fileName(deviceID) { batch.own = replica }
                // File providers can keep conflicting versions. Read each, never silently delete one.
                for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] {
                    guard batch.replicas.count < maximumPeers else { throw StateStore.Failure(503, "В папке слишком много конфликтующих копий.") }
                    batch.replicas.append(try checkedRead(version.url, actor: actor))
                }
            } catch Transfer.unavailable { batch.pending = true }
        }
        return batch
    }
    static func save(_ replica: CloudReplica, in batch: Batch) throws {
        guard !batch.pending, replica != batch.own else { return }
        let file = batch.folder.appendingPathComponent(fileName(replica.deviceID))
        let data = try JSONEncoder().encode(replica)
        guard data.count <= CloudReplica.byteLimit else { throw StateStore.Failure(503, "Файл синхронизации слишком большой.") }
        try coordinated(file, write: true) { url in
            // If this device's cloud copy changed since reading, retry the whole merge.
            if manager.fileExists(atPath: url.path) {
                let latest = try readDirect(url, actor: replica.deviceID)
                guard latest == batch.own else { throw Transfer.unavailable }
            } else if batch.own != nil { throw Transfer.unavailable }
            try data.write(to: url, options: .atomic)
        }
    }
}
