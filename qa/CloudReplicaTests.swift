// Run on macOS: swiftc native/Shared/{StateStore,CloudSyncStore}.swift qa/CloudReplicaTests.swift -o /tmp/ritm-cloud-qa && /tmp/ritm-cloud-qa
import Foundation

private func qa(_ condition: @autoclosure () throws -> Bool, _ detail: String) rethrows {
    if try !condition() { fputs("ERROR: \(detail)\n", stderr); exit(1) }
}

@main struct CloudQA {
    static let aID = "00000000-0000-4000-8000-000000000001"
    static let bID = "00000000-0000-4000-8000-000000000002"
    static let day1 = "2026-12-30", day2 = "2026-12-31"
    static func habit(_ id:String,_ name:String = "Привычка") -> StateStore.Habit {
        .init(id:id,name:name,icon:"walk",color:"sage",schedule:[0,1,2,3,4,5,6],target:3,unit:"км",note:"",startDate:"2026-12-30",archivedAt:nil)
    }
    static func contents(_ hs:[StateStore.Habit], _ logs:[String:[String:Int]] = [:]) -> StateStore.Contents { .init(habits:hs,logs:logs) }
    static func clone(_ replica:CloudReplica) throws -> CloudReplica { try JSONDecoder().decode(CloudReplica.self,from:JSONEncoder().encode(replica)) }
    static func main() throws {
        let empty=contents([]), h1=habit("walk","Прогулка"), h2=habit("read","Чтение")
        var a=CloudReplica(deviceID:aID),b=CloudReplica(deviceID:bID)
        // Two devices created independent histories before enabling automatic sync.
        try a.recordChanges(from:empty,to:contents([h1],["walk":[day1:1]]))
        try b.recordChanges(from:empty,to:contents([h2],["read":[day2:2]]))
        let aInitial=a,bInitial=b;try a.merge(bInitial);try b.merge(aInitial)
        let expected = try a.materialized(); try qa(expected == b.materialized(),"offline independently created histories converge")
        qa(Set(expected.habits.map(\.id)) == ["walk","read"],"both independent habits retained")
        qa(expected.logs["walk"]?[day1] == 1 && expected.logs["read"]?[day2] == 2,"both independent marks retained")
        // Different devices edit different days of the same habit. Preserve both.
        var stateA=expected,stateB=expected
        stateA.logs["walk",default:[:]][day1]=3
        stateB.logs["walk",default:[:]][day2]=2
        try a.recordChanges(from:expected,to:stateA);try b.recordChanges(from:expected,to:stateB)
        let a2=a,b2=b;try a.merge(b2);try b.merge(a2)
        let both=try a.materialized();try qa(both==b.materialized(),"cross-device independent day edits converge")
        qa(both.logs["walk"]?[day1]==3 && both.logs["walk"]?[day2]==2,"distinct marks both survive")
        // Replay an old or duplicate file. No new event, revision, or change.
        let beforeReplay=try a.materialized();try a.merge(aInitial);try a.merge(bInitial);try a.merge(b2);try a.merge(b2)
        try qa(a.materialized()==beforeReplay,"out-of-order old files and duplicate delivery have no effect")
        // Same record changed concurrently: deterministic tie resolution and subsequent edit wins.
        var x=beforeReplay,y=beforeReplay;x.logs["walk",default:[:]][day1]=1;y.logs["walk",default:[:]][day1]=2
        try a.recordChanges(from:beforeReplay,to:x);try b.recordChanges(from:beforeReplay,to:y)
        let a3=a,b3=b;try a.merge(b3);try b.merge(a3)
        let conflict=try a.materialized();try qa(conflict==b.materialized(),"same-entry conflicts use deterministic order")
        qa([1,2].contains(conflict.logs["walk"]?[day1] ?? -1),"absolute counter winner is one actual edit")
        // Persistence/relaunch and update after observing remote clock. No wall clock dependency.
        a=try clone(a);b=try clone(b)
        var clear=conflict;clear.logs["walk"]?.removeValue(forKey:day1)
        try a.recordChanges(from:conflict,to:clear);try b.merge(a)
        try qa((a.materialized().logs["walk"]?[day1] ?? 0)==0,"mark tombstone applied locally")
        try qa((b.materialized().logs["walk"]?[day1] ?? 0)==0,"mark tombstone replicated")
        try b.merge(a3);try b.merge(b3)
        try qa((b.materialized().logs["walk"]?[day1] ?? 0)==0,"stale edit does not resurrect cleared mark")
        // A confirmed replacement removes an entire habit. Old snapshots must not resurrect it.
        let old=try a.materialized();let restored=contents(old.habits.filter{$0.id != "walk"},old.logs.filter{$0.key != "walk"})
        try a.recordChanges(from:old,to:restored);try b.merge(a);try b.merge(aInitial);try b.merge(a2)
        let afterRestore=try b.materialized();qa(!afterRestore.habits.contains{$0.id=="walk"},"removed habit stays removed after replay")
        qa(afterRestore.logs["walk"]==nil,"removed habit cannot expose orphaned marks")
        qa(afterRestore.habits.contains{$0.id=="read"} && afterRestore.logs["read"]?[day2]==2,"unrelated habit survives replacement")
        // A wholly new habit created offline on a disconnected peer isn't erased by an older replacement.
        var peer=CloudReplica(deviceID:"00000000-0000-4000-8000-000000000003");let new=habit("language","Сербский")
        try peer.recordChanges(from:empty,to:contents([new],["language":[day2:1]]));try b.merge(peer);try peer.merge(b)
        try qa(b.materialized()==peer.materialized(),"connecting previously unknown peer merges, never overwrites")
        try qa(b.materialized().logs["language"]?[day2]==1,"previously unseen user edits preserved")
        // Cloned actor with divergent same-counter values must be rejected, never silently select one.
        var cloneA=CloudReplica(deviceID:aID),cloneB=CloudReplica(deviceID:aID)
        try cloneA.recordChanges(from:empty,to:contents([h1],["walk":[day1:1]]))
        try cloneB.recordChanges(from:empty,to:contents([h1],["walk":[day1:2]]))
        let cloneBefore=cloneA;do { try cloneA.merge(cloneB);qa(false,"divergent duplicate actor accepted") } catch {}
        qa(cloneA==cloneBefore,"invalid merge atomic")
        try diskChecks(h1,h2)
        // Windows-generated fixture must decode directly in Apple's real Codable implementation.
        let windowsFixture = URL(fileURLWithPath:"qa/fixtures/windows-replica-v1.json")
        if FileManager.default.fileExists(atPath:windowsFixture.path) {
            let imported = try JSONDecoder().decode(CloudReplica.self,from:Data(contentsOf:windowsFixture))
            try imported.validate();let view=try imported.materialized()
            qa(Set(view.habits.map(\.id)) == ["apple-walk","windows-read"],"Windows schema decodes on Apple")
            qa((view.logs["apple-walk"]?[day1] ?? 0)==0 && view.logs["apple-walk"]?[day2]==3 && view.logs["windows-read"]?[day2]==1,"Windows history and tombstones decode on Apple")
        }
        print("CloudReplica checks passed: offline peer merge, changes on different days, deterministic same-record conflict, serialization, tombstones, replay and non-destructive first sync.")
    }
    static func diskChecks(_ h1:StateStore.Habit,_ h2:StateStore.Habit) throws {
        let fs=FileManager.default, root=fs.temporaryDirectory.appendingPathComponent("ritm-cloud-qa-"+UUID().uuidString,isDirectory:true)
        try fs.createDirectory(at:root,withIntermediateDirectories:true);defer { try? fs.removeItem(at:root) }
        let shared=root.appendingPathComponent("shared",isDirectory:true);try fs.createDirectory(at:shared,withIntermediateDirectories:true)
        let pa=root.appendingPathComponent("a/journal.json"),pb=root.appendingPathComponent("b/journal.json")
        var a=StateStore(fileURL:pa),b=StateStore(fileURL:pb)
        func operation(_ store: StateStore,_ ops:[[String:Any]]) throws -> Int {
            let body=String(decoding:try JSONSerialization.data(withJSONObject:["ops":ops,"accountScope":StateStore.scope]),as:UTF8.self)
            let r=store.handle(path:"/api/ops",method:"POST",body:body);return r["status"] as! Int
        }
        func habitOp(_ h:StateStore.Habit) throws -> [String:Any] {
            ["kind":"upsertHabit","habit":try JSONSerialization.jsonObject(with:JSONEncoder().encode(h))]
        }
        func logOp(_ id:String,_ date:String,_ value:Int)->[String:Any] { ["kind":"setLog","habitId":id,"date":date,"value":value] }
        func snapshot(_ store:StateStore) throws -> StateStore.Contents {
            let response=store.handle(path:"/api/state",method:"GET",body:nil);qa(response["status"] as? Int == 200,"read local API")
            return try JSONDecoder().decode(StateStore.Contents.self,from:Data((response["body"] as! String).utf8))
        }
        func sync(_ store:StateStore,_ dir:URL?=nil) {
            let r=store.synchronize(directory:dir ?? shared);qa(r["ok"] as? Bool == true,"folder sync failed " + (r["error"] as? String ?? ""))
        }
        try qa(operation(a,[habitOp(h1),logOp("walk",day1,2)])==200,"local A before connecting")
        try qa(operation(b,[habitOp(h2),logOp("read",day2,3)])==200,"local B before connecting")
        sync(a);sync(b);sync(a);sync(b)
        let united=try snapshot(a);try qa(united==snapshot(b),"real per-device folder converges")
        qa(united.habits.count==2,"first sync preserves existing diaries")
        qa(united.logs["walk"]?[day1]==2 && united.logs["read"]?[day2]==3,"real folder preserved offline marks")
        let folder=shared.appendingPathComponent("Ritm-Sync-v1",isDirectory:true)
        let originalFiles=try fs.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).filter{$0.lastPathComponent.hasPrefix("device-") && $0.pathExtension=="json"}
        qa(originalFiles.count==2,"one cloud replica per installation")
        let old=try Data(contentsOf:originalFiles[0]),oldName=originalFiles[0].deletingPathExtension().lastPathComponent
        // Reload from actual disk, then create local edit when provider path is broken.
        a=StateStore(fileURL:pa);b=StateStore(fileURL:pb)
        let inaccessible=root.appendingPathComponent("not-a-folder");try Data("offline".utf8).write(to:inaccessible)
        let failed=a.synchronize(directory:inaccessible);qa(failed["ok"] as? Bool == false,"inaccessible folder reported failure")
        try qa(snapshot(a)==united,"failed provider leaves local data untouched")
        try qa(operation(a,[logOp("walk",day1,0)])==200,"local edits still work with unavailable folder")
        sync(a);sync(b)
        try qa((snapshot(b).logs["walk"]?[day1] ?? 0)==0,"offline edit uploads after provider recovery")
        // Simulate a delayed iCloud conflict copy. A tombstone must win, not the stale file.
        let replay=folder.appendingPathComponent(oldName+" stale.json");try old.write(to:replay,options:.atomic)
        sync(a);sync(b);try qa((snapshot(b).logs["walk"]?[day1] ?? 0)==0,"late stale provider file ignored")
        // A malformed participant is detected and never causes the local diary to become empty.
        let corrupt=folder.appendingPathComponent("device-00000000-0000-4000-8000-000000000009.json");try Data("bad".utf8).write(to:corrupt)
        let before=try snapshot(a),failure=a.synchronize(directory:shared);qa(failure["ok"] as? Bool == false,"invalid participant detected")
        try qa(snapshot(a)==before,"corrupt folder cannot overwrite local state")
        try fs.removeItem(at:corrupt);sync(a);sync(b)
        let final=try snapshot(a);try qa(final==snapshot(b),"provider recovery reconverges")
        print("StateStore and coordinated folder checks passed.")
    }

}
