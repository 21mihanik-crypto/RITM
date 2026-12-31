// Run on macOS: swiftc native/Shared/StateStore.swift qa/StateStoreTests.swift -o /tmp/ritm-state-qa && /tmp/ritm-state-qa
import Foundation

private func check(_ condition: @autoclosure () -> Bool, _ detail: String) {
    if !condition() { fputs("ERROR: \(detail)\n", stderr); exit(1) }
}

@main struct QA {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ritm-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("journal.json")
        var journal = StateStore(fileURL: path)
        func req(_ ops: [[String: Any]]? = nil, _ version: Int? = nil, _ scope: String = StateStore.scope) throws -> (Int, [String: Any]) {
            var input: String?
            if let ops = ops {
                var args: [String: Any] = ["ops": ops, "accountScope": scope]
                if let v = version { args["baseVersion"] = v }
                input = String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self)
            }
            let response = journal.handle(path: ops == nil ? "/api/state" : "/api/ops", method: ops == nil ? "GET" : "POST", body: input)
            let status = response["status"] as! Int, body = response["body"] as! String
            return (status, try JSONSerialization.jsonObject(with: Data(body.utf8)) as! [String: Any])
        }
        let habit: [String: Any] = ["id": "walking", "name": "Прогулка", "icon": "walk", "color": "sage", "schedule": [1, 3, 5], "target": 3, "unit": "км", "note": "—", "startDate": "2024-02-29", "archivedAt": NSNull()]
        let new = ["kind":"upsertHabit", "habit":habit] as [String: Any]
        func log(_ date: String, _ value: Int) -> [String: Any] { ["kind":"setLog", "habitId":"walking", "date":date, "value":value] }
        let initial = try req(); check(initial.0 == 200 && initial.1["version"] as? Int == 0, "first launch")
        let create = try req([new, log("2024-03-01", 1), log("2024-03-01", 3)]); check(create.0 == 200 && create.1["version"] as? Int == 1, "create + count")
        check((create.1["habits"] as? [[String: Any]])?.first?["archivedAt"] is NSNull, "archive null in wire format")
        let retry = try req([log("2024-03-01", 3)]); check(retry.1["version"] as? Int == 1, "absolute retry idempotent")
        journal = StateStore(fileURL: path)
        let loaded = try req(); check(loaded.1["version"] as? Int == 1, "disk reload")
        check((loaded.1["logs"] as? [String:[String:Int]])?["walking"]?["2024-03-01"] == 3, "counter survives reload")
        let invalid = try req([log("2024-03-01",0),log("2026-02-31",1)]); check(invalid.0 == 400, "reject impossible date and entire batch")
        let unchanged = try req(); check((unchanged.1["logs"] as? [String:[String:Int]])?["walking"]?["2024-03-01"] == 3, "atomic invalid batch")
        let wrongScope = try req([log("2024-03-01",0)], nil, "other"); check(wrongScope.0 == 409, "foreign scope")
        let backup = ["habits": [habit], "logs": ["walking": ["2024-03-01":2]]] as [String:Any]
        let restore = [["kind":"replaceState", "state":backup] as [String:Any]]
        let stale = try req(restore, 0);check(stale.0 == 409, "stale restore rejected")
        let restored = try req(restore, 1);check(restored.0 == 200 && (restored.1["logs"] as? [String:[String:Int]])?["walking"]?["2024-03-01"] == 2, "web backup compatible")
        let cleared = try req([log("2024-03-01",0)]);check((cleared.1["logs"] as? [String:[String:Int]])?["walking"] == nil, "undo clears empty entries")
        let broken = "not-json".data(using:.utf8)!;try broken.write(to:path,options:.atomic);journal=StateStore(fileURL:path)
        let readError = try req();check(readError.0 == 503, "corrupt journal is not treated as empty")
        let writeError = try req([new]);check(writeError.0 == 503, "cannot overwrite corrupt journal")
        let unchangedDisk = try Data(contentsOf:path);check(unchangedDisk == broken, "corrupt bytes preserved")
        check(StateStore.validDate("2000-02-29") && !StateStore.validDate("2100-02-29"), "Gregorian leap years")
        print("StateStore checks passed: durable first launch/count, undo, atomic transactions, restore, local account and corruption handling.")
    }
}
