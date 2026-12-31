// Compile with native/Shared/WidgetSnapshot.swift. Synthetic data in a fresh temporary folder only.
import Foundation
#if os(macOS)
import Darwin
#else
import Glibc
#endif

private func check(_ condition: Bool, _ reason: String) {
    guard condition else { fputs("Widget QA: \(reason)\n", stderr); exit(1) }
}
private func rejects(_ operation: () throws -> Void) -> Bool {
    do { try operation(); return false } catch { return true }
}
@main struct WidgetSnapshotQA {
    static func main() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("ritm-widget-qa-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); defer { try? fm.removeItem(at: root) }
        let directory = root.appendingPathComponent("summary", isDirectory: true), file = directory.appendingPathComponent(RitmWidgetSnapshotStore.fileName)
        let store = RitmWidgetSnapshotStore(directory: directory)
        let row = RitmWidgetSnapshot.Row(name: "Прочитать главу", icon: "book", color: "sage", value: 2, target: 2)
        let day1 = RitmWidgetSnapshot.Day(key: "2026-12-31", total: 3, done: 1, rows: [row])
        let day2 = RitmWidgetSnapshot.Day(key: "2027-01-01", total: 0, done: 0, rows: [])
        let s = RitmWidgetSnapshot(schema: 1, days: [day1, day2])
        check(rejects { _ = try store.read() }, "fresh install must report no snapshot")
        check(!fm.fileExists(atPath: directory.path), "reader created an unexpected folder")
        check(try store.write(s), "first publication")
        check(try !store.write(s), "unchanged display data must not republish")
        check(try RitmWidgetSnapshotStore(directory: directory).read() == s, "independent reader/restart")
        let da = try fm.attributesOfItem(atPath: directory.path), fa = try fm.attributesOfItem(atPath: file.path)
        check((da[.posixPermissions] as? NSNumber)?.intValue == 0o700, "directory mode")
        check((fa[.posixPermissions] as? NSNumber)?.intValue == 0o600, "file mode")
        let zone = TimeZone(identifier: "Europe/Belgrade")!, calendar = RitmWidgetSnapshot.calendar(zone: zone)
        func at(_ utc: String) -> Date { ISO8601DateFormatter().date(from: utc)! }
        check(s.day(at: at("2026-12-31T22:59:59Z"), calendar: calendar)?.percent == 33, "last local minute of 2026")
        check(s.day(at: at("2026-12-31T23:00:00Z"), calendar: calendar) == day2, "new local year; never carry old marks")
        check(s.day(at: at("2027-01-01T23:00:00Z"), calendar: calendar) == nil, "expired timeline")
        check(RitmWidgetSnapshot.dayKey(at("2026-03-29T22:00:00Z"), calendar: calendar) == "2026-03-30", "local summer date")
        check(RitmWidgetSnapshot.dayKey(at("2026-10-25T23:00:00Z"), calendar: calendar) == "2026-10-26", "local winter date")
        let next = RitmWidgetSnapshot(schema: 1, days: [day2])
        check(try store.write(next), "new snapshot must replace")
        check(try store.read() == next, "atomic replacement")
        check(rejects { _ = try store.write(.init(schema: 9, days: [day2])) }, "unsupported format")
        check(rejects { _ = try store.write(.init(schema: 1, days: [day1, day1])) }, "duplicate dates")
        check(rejects { _ = try store.write(.init(schema: 1, days: [.init(key: day1.key, total: 2, done: 3, rows: [])])) }, "invalid score")
        check(try store.read() == next, "failed write must preserve prior valid contents")
        try Data("broken".utf8).write(to: file)
        check(rejects { _ = try store.read() }, "corrupt snapshot must not render as zero progress")
        check(try store.write(s), "app can regenerate disposable corrupted summary")
        let bytes = try Data(contentsOf: file), obj = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        check(Set(obj.keys) == ["schema", "days"], "snapshot contains unexpected metadata")
        let savedDay = (obj["days"] as! [[String: Any]])[0], savedRow = (savedDay["rows"] as! [[String: Any]])[0]
        check(Set(savedDay.keys) == ["key", "rows", "done", "total"], "daily summary leaks non-display fields")
        check(Set(savedRow.keys) == ["name", "value", "target", "color", "icon"], "entry includes more than display data")
        print("RITM_WIDGET_SNAPSHOT_OK: private round trip, unchanged-write suppression, civil dates/DST, missing/expired, atomic replacement, corruption and bounds")
    }
}
