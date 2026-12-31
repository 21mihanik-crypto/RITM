// Synthetic, disposable CI only. Compile and sign separate binaries with the exact
// host and widget entitlements: test cross-process transport, not just JSON roundtrip.
import Foundation
import Darwin

@main struct WidgetSandboxProbe {
    static func main() throws {
        let store = try RitmWidgetSnapshotStore.live()
        let row = RitmWidgetSnapshot.Row(name: "Тест", icon: "sparkles", color: "#67815c", value: 1, target: 1)
        let day = RitmWidgetSnapshot.Day(key: "2027-01-01", total: 1, done: 1, rows: [row])
        let sample = RitmWidgetSnapshot(schema: 1, days: [day])
        if CommandLine.arguments.last == "writer" {
            guard try store.write(sample) else { throw NSError(domain: "widget-writer", code: 1) }
        } else {
            let result = try store.read()
            guard result == sample else { throw NSError(domain: "widget-reader", code: 1) }
            // Writing a *different* valid file must fail even though the current user owns it.
            let other = RitmWidgetSnapshot(schema: 1, days: [.init(key: "2027-01-02", total: 0, done: 0, rows: [])])
            do {
                _ = try store.write(other)
                throw NSError(domain: "read-only-sandbox-unexpectedly-writable", code: 3)
            } catch let error as NSError {
                guard error.domain == NSPOSIXErrorDomain && [Int(EACCES),Int(EPERM)].contains(error.code) else { throw error }
            }
            guard try store.read() == sample else { throw NSError(domain: "widget-mutated", code: 4) }
        }
        print("WIDGET_SANDBOX_\(CommandLine.arguments.last ?? "?")_OK")
    }
}
