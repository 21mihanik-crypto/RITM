import Foundation

/// Native authoritative journal. The bundled UI uses the same operation contract as the web app,
/// but this version never uses the network and never needs a service account.
final class StateStore {
    static let shared = StateStore()
    static let scope = "ritm-native-private-v1"
    private let lock = NSRecursiveLock()
    private let syncLock = NSLock()
    private let installationID = UUID().uuidString.lowercased()
    private let fileURL: URL
    private var state: Journal
    private var readFailure: Error?

    struct Habit: Codable, Equatable {
        var id: String
        var name: String
        var icon: String
        var color: String
        var schedule: [Int]
        var target: Int
        var unit: String
        var note: String
        var startDate: String
        var archivedAt: String?

        enum CodingKeys: String, CodingKey {
            case id, name, icon, color, schedule, target, unit, note, startDate, archivedAt
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(name, forKey: .name)
            try c.encode(icon, forKey: .icon)
            try c.encode(color, forKey: .color)
            try c.encode(schedule, forKey: .schedule)
            try c.encode(target, forKey: .target)
            try c.encode(unit, forKey: .unit)
            try c.encode(note, forKey: .note)
            try c.encode(startDate, forKey: .startDate)
            if let archivedAt = archivedAt { try c.encode(archivedAt, forKey: .archivedAt) }
            else { try c.encodeNil(forKey: .archivedAt) }
        }
    }

    struct Contents: Codable, Equatable {
        var habits: [Habit] = []
        var logs: [String: [String: Int]] = [:]
    }

    struct Journal: Codable, Equatable {
        var version = 0
        var habits: [Habit] = []
        var logs: [String: [String: Int]] = [:]
        var replica: CloudReplica? = nil

        var contents: Contents { Contents(habits: habits, logs: logs) }
    }

    struct WireReply: Encodable {
        var version: Int
        var habits: [Habit]
        var logs: [String: [String: Int]]
        var accountScope: String
    }

    struct Operation: Decodable {
        var kind: String
        var habit: Habit?
        var habitId: String?
        var date: String?
        var value: Int?
        var state: Contents?
    }

    struct Request: Decodable {
        var accountScope: String?
        var baseVersion: Int?
        var ops: [Operation]
    }

    struct Failure: Error {
        let status: Int
        let message: String
        let code: String?

        init(_ status: Int, _ message: String, code: String? = nil) {
            self.status = status
            self.message = message
            self.code = code
        }
    }

    init(fileURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        self.fileURL = fileURL ?? support.appendingPathComponent("Ritm", isDirectory: true)
            .appendingPathComponent("journal-v1.json", isDirectory: false)
        state = Journal()
        do {
            if FileManager.default.fileExists(atPath: self.fileURL.path) {
                let data = try Data(contentsOf: self.fileURL)
                let decoded = try JSONDecoder().decode(Journal.self, from: data)
                guard decoded.version >= 0 else { throw Failure(503, "Повреждён файл дневника.") }
                _ = try Self.validated(decoded.contents)
                if let replica = decoded.replica { try replica.validate(); guard try replica.materialized() == decoded.contents else { throw Failure(503, "Повреждены сведения о синхронизации.") } }
                state = decoded
            }
        } catch {
            // Never silently overwrite a damaged file with an empty journal.
            readFailure = error
        }
    }

    func handle(path: String, method: String, body: String?) -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        do {
            guard readFailure == nil else {
                throw Failure(503, "Не удалось прочитать сохранённый дневник. Файл оставлен без изменений.")
            }
            if path == "/api/state", method == "GET" {
                return try response()
            }
            guard path == "/api/ops", method == "POST" else {
                throw Failure(405, "Запрос не поддерживается.")
            }
            guard let bytes = body?.data(using: .utf8), bytes.count <= 850_000 else {
                throw Failure(413, "Слишком большой объём данных.")
            }
            let request: Request
            do { request = try JSONDecoder().decode(Request.self, from: bytes) }
            catch { throw Failure(400, "Не удалось прочитать изменения.") }
            if let scope = request.accountScope, scope != Self.scope {
                throw Failure(409, "Изменения относятся к другому дневнику.", code: "ACCOUNT_CHANGED")
            }
            guard !request.ops.isEmpty, request.ops.count <= 250 else {
                throw Failure(400, "Некорректные изменения.")
            }
            if let version = request.baseVersion, version < 0 {
                throw Failure(400, "Некорректная версия дневника.")
            }

            var next = state
            for op in request.ops {
                switch op.kind {
                case "upsertHabit":
                    guard let habit = op.habit else { throw Failure(400, "Некорректная привычка.") }
                    let clean = try Self.validate(habit)
                    if let i = next.habits.firstIndex(where: { $0.id == clean.id }) {
                        next.habits[i] = clean
                    } else {
                        guard next.habits.count < 240 else { throw Failure(400, "Достигнут предел привычек.") }
                        next.habits.append(clean)
                    }
                case "setLog":
                    guard let id = op.habitId, let date = op.date, let value = op.value,
                          next.habits.contains(where: { $0.id == id }), Self.validDate(date),
                          (0...1_000_000).contains(value) else {
                        throw Failure(400, "Некорректная отметка.")
                    }
                    if value == 0 {
                        next.logs[id]?.removeValue(forKey: date)
                        if next.logs[id]?.isEmpty == true { next.logs.removeValue(forKey: id) }
                    } else {
                        next.logs[id, default: [:]][date] = value
                    }
                case "replaceState":
                    guard let data = op.state else { throw Failure(400, "Некорректная резервная копия.") }
                    let clean = try Self.validated(data)
                    next.habits = clean.habits
                    next.logs = clean.logs
                default:
                    throw Failure(400, "Неизвестное действие.")
                }
            }
            let data = try JSONEncoder().encode(next.contents)
            guard data.count <= 750_000 else { throw Failure(413, "Слишком большой объём данных.") }
            if next == state { return try response() }
            if request.ops.contains(where: { $0.kind == "replaceState" }),
               let version = request.baseVersion, version != state.version {
                throw Failure(409, "Дневник уже изменился. Повтори импорт после проверки.")
            }
            guard state.version < Int.max else { throw Failure(503, "Не удалось сохранить дневник.") }
            next.version += 1
            // Keep per-field metadata in the same atomic write as the local journal.
            var replica = try currentReplica()
            try replica.recordChanges(from: state.contents, to: next.contents)
            let normalized = try replica.materialized()
            next.habits = normalized.habits
            next.logs = normalized.logs
            next.replica = replica
            // Acknowledgement is returned only after an atomic disk write succeeds.
            try save(next)
            return try response()
        } catch let error as Failure {
            var payload = ["error": error.message]
            if let code = error.code { payload["code"] = code }
            return Self.packet(status: error.status, payload: payload)
        } catch {
            return Self.packet(status: 503, payload: ["error": "Не удалось сохранить данные на устройстве."])
        }
    }

    private func save(_ next: Journal) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true, attributes: nil)
        try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
        state = next
    }
    private func currentReplica() throws -> CloudReplica {
        if let existing = state.replica { return existing }
        var replica = CloudReplica(deviceID: installationID)
        try replica.recordChanges(from: Contents(), to: state.contents)
        return replica
    }
    /// Called while the caller holds security-scoped access to the selected directory.
    /// Local commit always precedes uploading; failed cloud writes never roll back local edits.
    func synchronize(directory: URL) -> [String: Any] {
        var changed = false, peerSeen = false
        func packet(ok: Bool, pending: Bool, status: String, error: String? = nil) -> [String: Any] {
            lock.lock()
            defer { lock.unlock() }
            var result: [String: Any] = ["ok": ok, "pending": pending, "status": status, "changed": changed, "version": state.version, "peerSeen": peerSeen]
            if ok && !pending { result["lastSync"] = ISO8601DateFormatter().string(from: Date()) }
            if let error { result["error"] = error }
            return result
        }
        guard syncLock.try() else { return packet(ok: false, pending: true, status: "pending") }
        defer { syncLock.unlock() }
        // Never hold the journal lock while a File Provider coordinates/downloads a remote file.
        func snapshotIdentity() throws -> String {
            lock.lock()
            defer { lock.unlock() }
            guard readFailure == nil else { throw Failure(503, "Локальный дневник повреждён; файл оставлен без изменений.") }
            return try currentReplica().deviceID
        }
        func commit(_ batch: CloudReplicaFiles.Batch) throws -> (CloudReplica, Int) {
            lock.lock()
            defer { lock.unlock() }
            var replica = try currentReplica() // includes edits made while provider I/O was pending
            for remote in batch.replicas { try replica.merge(remote) }
            let merged = try replica.materialized()
            guard try JSONEncoder().encode(merged).count <= 750_000 else { throw Failure(413, "Объединённый дневник слишком большой. Данные сохранены отдельно.") }
            var next = state
            if merged != state.contents {
                guard state.version < Int.max else { throw Failure(503, "Переполнена версия дневника.") }
                next.version += 1
                next.habits = merged.habits
                next.logs = merged.logs
            }
            next.replica = replica
            if next != state {
                let priorVersion = state.version
                try save(next)
                changed = next.version != priorVersion
            }
            return (replica, state.version)
        }
        do {
            let deviceID = try snapshotIdentity()
            let batch = try CloudReplicaFiles.load(directory: directory, deviceID: deviceID)
            peerSeen = batch.replicas.contains { $0.deviceID != deviceID }
            // A provider placeholder may initially hide records; keep the journal untouched until download completes.
            if batch.pending { return packet(ok: false, pending: true, status: "pending") }
            let (replica, exportedVersion) = try commit(batch)
            try CloudReplicaFiles.save(replica, in: batch)
            lock.lock()
            let editedDuringTransfer = state.version != exportedVersion
            lock.unlock()
            return editedDuringTransfer ? packet(ok: false, pending: true, status: "pending") : packet(ok: true, pending: false, status: "synced")
        } catch CloudReplicaFiles.Transfer.unavailable {
            return packet(ok: false, pending: true, status: "pending")
        } catch let error as Failure {
            return packet(ok: false, pending: false, status: "error", error: error.message)
        } catch {
            return packet(ok: false, pending: false, status: "error", error: "Не удалось прочитать или обновить папку. Локальные данные сохранены.")
        }
    }

    private func response() throws -> [String: Any] {
        return try Self.packet(status: 200, encodable: WireReply(
            version: state.version, habits: state.habits, logs: state.logs, accountScope: Self.scope))
    }

    private static func packet<T: Encodable>(status: Int, encodable: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(encodable)
        return ["status": status, "body": String(decoding: data, as: UTF8.self)]
    }

    private static func packet(status: Int, payload: [String: String]) -> [String: Any] {
        (try? packet(status: status, encodable: payload))
            ?? ["status": 503, "body": "{\"error\":\"Local storage error\"}"]
    }

    private static func validText(_ text: String, max: Int, required: Bool = false) -> Bool {
        guard text.utf16.count <= max, !required || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !text.unicodeScalars.contains { $0.value < 32 && ![9, 10, 13].contains(Int($0.value)) }
    }

    static func validID(_ id: String) -> Bool {
        let denied: Set<String> = ["__proto__", "prototype", "constructor", "toString", "valueOf", "hasOwnProperty",
                                   "isPrototypeOf", "propertyIsEnumerable", "toLocaleString",
                                   "__defineGetter__", "__defineSetter__", "__lookupGetter__", "__lookupSetter__"]
        return !denied.contains(id) && (1...96).contains(id.utf8.count) && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 45
        }
    }

    static func validDate(_ date: String) -> Bool {
        let bytes = Array(date.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
              bytes.enumerated().allSatisfy({ $0.offset == 4 || $0.offset == 7 || (48...57).contains($0.element) }),
              let y = Int(date.prefix(4)), let m = Int(date.dropFirst(5).prefix(2)), let d = Int(date.suffix(2)),
              (1970...2200).contains(y), (1...12).contains(m) else { return false }
        let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...days[m - 1]).contains(d)
    }

    static func validate(_ habit: Habit) throws -> Habit {
        guard validID(habit.id), validText(habit.name, max: 120, required: true),
              validText(habit.icon, max: 64, required: true), validText(habit.color, max: 64, required: true),
              !habit.schedule.isEmpty, habit.schedule.count <= 7,
              Set(habit.schedule).count == habit.schedule.count,
              habit.schedule.allSatisfy({ (0...6).contains($0) }), (1...1_000_000).contains(habit.target),
              validText(habit.unit, max: 60), validText(habit.note, max: 1_600), validDate(habit.startDate),
              habit.archivedAt.map({ validDate($0) && $0 >= habit.startDate }) ?? true else {
            throw Failure(400, "Некорректная привычка.")
        }
        var copy = habit
        copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    static func validated(_ data: Contents) throws -> Contents {
        guard data.habits.count <= 240 else { throw Failure(400, "Слишком много привычек.") }
        let habits = try data.habits.map(validate)
        let ids = Set(habits.map(\.id))
        guard ids.count == habits.count else { throw Failure(400, "Привычки повторяются.") }
        var logs: [String: [String: Int]] = [:]
        var count = 0
        for (id, entries) in data.logs {
            guard ids.contains(id) else { throw Failure(400, "Некорректные отметки.") }
            for (date, value) in entries {
                count += 1
                guard count <= 55_000, validDate(date), (0...1_000_000).contains(value) else {
                    throw Failure(400, "Некорректные отметки.")
                }
                if value > 0 { logs[id, default: [:]][date] = value }
            }
        }
        return Contents(habits: habits, logs: logs)
    }
}
