#if os(macOS) || os(Linux)
import Foundation
#if os(macOS)
import Darwin
#else
import Glibc
#endif

// A deliberately one-way, display-only format. No journal IDs, history, notes, account info,
// bookmarks, sync paths or credentials leave the host application's container.
struct RitmWidgetSnapshot: Codable, Equatable {
    static let kind = "app.ritm.habits.today"
    static let horizon = 8
    let schema: Int
    let days: [Day]

    struct Day: Codable, Equatable {
        let key: String
        let total: Int
        let done: Int
        let rows: [Row]
        var percent: Int { total == 0 ? 0 : Int((Double(done) * 100 / Double(total)).rounded()) }
    }
    struct Row: Codable, Equatable {
        let name: String
        let icon: String
        let color: String
        let value: Int
        let target: Int
        var completed: Bool { value >= target }
    }
    static func calendar(zone: TimeZone = .current) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    func day(at date: Date, calendar: Calendar = RitmWidgetSnapshot.calendar()) -> Day? {
        let key = Self.dayKey(date, calendar: calendar)
        return days.first { $0.key == key }
    }
    fileprivate var isValid: Bool {
        guard schema == 1, (1...Self.horizon).contains(days.count),
              Set(days.map(\.key)).count == days.count else { return false }
        return days.allSatisfy { day in
            let b = Array(day.key.utf8)
            return b.count == 10 && b[4] == 45 && b[7] == 45 &&
                b.enumerated().allSatisfy { $0.offset == 4 || $0.offset == 7 || (48...57).contains($0.element) } &&
                (0...240).contains(day.total) && (0...day.total).contains(day.done) &&
                day.rows.count <= min(3, day.total) && day.rows.allSatisfy { row in
                    !row.name.isEmpty && row.name.utf16.count <= 120 && row.icon.utf8.count <= 64 &&
                    row.color.utf8.count <= 64 && (1...1_000_000).contains(row.target) &&
                    (0...row.target).contains(row.value)
                }
        }
    }
}

/// The only shared directory in this ad hoc macOS build. Production App Store builds can use
/// a provisioned App Group instead; never guess a Group Container or read the app's journal.
/// Host entitlement is scoped to this one directory, extension entitlement is read-only.
struct RitmWidgetSnapshotStore {
    static let fileName = "today-v1.json"
    static let byteLimit = 64 * 1024
    let directory: URL

    enum Failure: Error { case missing, corrupt, unsafeFile }

    static func live() throws -> Self {
        // Foundation's homeDirectoryForCurrentUser may be sandbox-relative; use the OS account's
        // home only to construct the exact entitled destination, not to enumerate nearby files.
        var record = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 32_768)
        let home: String? = buffer.withUnsafeMutableBufferPointer { b in
            guard getpwuid_r(getuid(), &record, b.baseAddress!, b.count, &result) == 0,
                  result != nil, let path = record.pw_dir else { return nil }
            return String(cString: path)
        }
        guard let home, home.hasPrefix("/"), home != "/" else { throw Failure.unsafeFile }
        let url = URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/RitmWidgetSnapshot", isDirectory: true)
        return Self(directory: url)
    }

    private func dirFD(create: Bool) throws -> Int32 {
        if create && mkdir(directory.path, 0o700) == -1 && errno != EEXIST { throw error() }
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd != -1 else { if errno == ENOENT { throw Failure.missing }; throw error() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              info.st_uid == geteuid(), (info.st_mode & 0o077) == 0 else {
            close(fd); throw Failure.unsafeFile
        }
        return fd
    }
    private func error() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    private func read(in directoryFD: Int32) throws -> RitmWidgetSnapshot {
        let fd = openat(directoryFD, Self.fileName, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd != -1 else {
            if errno == ENOENT { throw Failure.missing }
            if errno == ELOOP { throw Failure.unsafeFile }
            throw error()
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_uid == geteuid(), info.st_nlink == 1, (info.st_mode & 0o077) == 0 else { throw Failure.unsafeFile }
        guard info.st_size <= Self.byteLimit else { throw Failure.corrupt }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.read(upToCount: Self.byteLimit + 1), data.count <= Self.byteLimit,
              let value = try? JSONDecoder().decode(RitmWidgetSnapshot.self, from: data),
              value.isValid else { throw Failure.corrupt }
        return value
    }
    func read() throws -> RitmWidgetSnapshot {
        let fd = try dirFD(create: false); defer { close(fd) }
        return try read(in: fd)
    }

    /// Publish atomically in the same user-private directory. Never follow symlinks, truncate an
    /// existing entry, overwrite the actual diary, or use user-provided paths/filenames.
    @discardableResult func write(_ value: RitmWidgetSnapshot) throws -> Bool {
        guard value.isValid else { throw Failure.corrupt }
        let fd = try dirFD(create: true); defer { close(fd) }
        do { if try read(in: fd) == value { return false } }
        catch Failure.missing { /* first successful launch */ }
        catch Failure.corrupt { /* repair only our disposable snapshot */ }
        let bytes = try JSONEncoder().encode(value)
        guard bytes.count <= Self.byteLimit else { throw Failure.corrupt }
        let tmp = ".snapshot-" + UUID().uuidString
        let tempFD = openat(fd, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard tempFD != -1 else { throw error() }
        defer { close(tempFD); unlinkat(fd, tmp, 0) }
        try FileHandle(fileDescriptor: tempFD, closeOnDealloc: false).write(contentsOf: bytes)
        guard renameat(fd, tmp, fd, Self.fileName) == 0 else { throw error() }
        return true
    }
}
#endif
