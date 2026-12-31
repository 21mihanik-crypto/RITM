#if os(macOS)
import Foundation
import WidgetKit
import OSLog

/// Sole writer. Publishes display data only, not a second editable copy of the journal.
@MainActor enum RitmWidgetPublisher {
    private static let log = Logger(subsystem: "app.ritm.habits", category: "widget-snapshot")
    private static var lastKey: String?
    private static var pendingReload: Task<Void, Never>?

    static func makeSnapshot(model: RitmModel, today: String) -> RitmWidgetSnapshot {
        let days: [RitmWidgetSnapshot.Day] = (0..<RitmWidgetSnapshot.horizon).map { offset in
            let key = RitmCalendar.shift(today, by: offset)
            let score = model.score(key)
            let rows = score.list.prefix(3).map { habit -> RitmWidgetSnapshot.Row in
                let name = habit.name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                return .init(name: name, icon: supportedIcon(habit.icon), color: supportedColor(habit.color),
                             value: min(model.value(habit, key), habit.target), target: habit.target)
            }
            return .init(key: key, total: score.total, done: score.done, rows: rows)
        }
        return .init(schema: 1, days: days)
    }
    private static func supportedIcon(_ s: String) -> String {
        ["chat", "walk", "book", "drop", "leaf", "moon", "coffee", "target"].contains(s) ? s : "leaf"
    }
    private static func supportedColor(_ s: String) -> String {
        ["sage", "amber", "lavender", "blue", "rose", "orange"].contains(s) ? s : "sage"
    }
    static func publish(model: RitmModel) {
        // Model tests/smoke operate solely on synthetic state. Write their snapshot to a fresh
        // per-run directory, never to the user's real summary or WidgetCenter.
        let today = RitmCalendar.day(), key = "\(today):\(model.version)"
        guard lastKey != key else { return }
        do {
            let store: RitmWidgetSnapshotStore
            if let root = RitmSmokeTest.dataRoot {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                store = .init(directory: root.appendingPathComponent("widget", isDirectory: true))
            } else { store = try .live() }
            let changed = try store.write(makeSnapshot(model: model, today: today))
            lastKey = key
            guard changed, !RitmSmokeTest.enabled else { return }
            // Coalesce rapid edits; WidgetKit decides when to display the new timeline.
            pendingReload?.cancel()
            pendingReload = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                WidgetCenter.shared.reloadTimelines(ofKind: RitmWidgetSnapshot.kind)
            }
        } catch {
            // A snapshot is optional. A failure (e.g. blocked directory) must never prevent
            // saving the journal, and must not expose habit titles or paths in a public log.
            log.error("Could not publish today's widget snapshot")
        }
    }
}
#endif
