// Foundation + SwiftUI model parity; MUST run with --ritm-smoke-test and temporary journal.
import Foundation
import SwiftUI

private func require(_ condition: @autoclosure () -> Bool,_ message: String) {
    if !condition() { fputs("ERROR: \(message)\n",stderr); exit(1) }
}

@main @MainActor struct NativeModelQA {
    static func main() throws {
        require(RitmSmokeTest.enabled,"QA must use explicit isolated smoke mode")
        guard let root = RitmSmokeTest.dataRoot else { throw CocoaError(.fileWriteUnknown) }
        let journal = root.appendingPathComponent("model-qa-"+UUID().uuidString+".json")
        defer { try? FileManager.default.removeItem(at:journal) }
        let a=RitmModel(store: StateStore(fileURL:journal));require(a.habits.isEmpty,"isolated first launch empty")
        require(RitmCalendar.shift("2024-03-01",by:-1)=="2024-02-29","local leap day")
        require(RitmCalendar.week("2027-01-03")=="2026-12-28","week crosses year boundary")
        require(RitmCalendar.month("2026-12-31",by:1)=="2027-01-01","month crosses year boundary")
        for d in ["2026-03-28","2026-10-24"] {let next=RitmCalendar.shift(d,by:1);require(RitmCalendar.shift(next,by:-1)==d,"DST-safe local date shifts")}
        let today=RitmCalendar.day(),yesterday=RitmCalendar.shift(today,by:-1),tomorrow=RitmCalendar.shift(today,by:1)
        let counted=StateStore.Habit(id:"qa-counter",name:"QA counted habit",icon:"walk",color:"sage",schedule:[0,1,2,3,4,5,6],target:3,unit:"км",note:"",startDate:today,archivedAt:nil)
        var once=counted;once.id="qa-daily";once.name="QA once";once.target=1
        require(a.upsert(counted)&&a.upsert(once),"create native habits")
        require(a.score(today).total==2 && a.score(today).done==0,"initial score")
        require(!a.setLog(habitID:counted.id,date:tomorrow,value:1),"future disallowed")
        require(!a.setLog(habitID:counted.id,date:yesterday,value:1),"pre-start disallowed")
        a.mark(counted,date:today,delta:1);a.mark(counted,date:today,delta:1)
        require(a.value(counted,today)==2 && a.score(today).done==0,"partial goal does not count complete")
        a.mark(counted,date:today,delta:1);a.mark(counted,date:today,delta:1)
        require(a.value(counted,today)==3 && a.score(today).done==1,"counter bounded by goal")
        a.mark(once,date:today,delta:1);require(a.value(once,today)==1 && a.score(today).pct==100,"binary completion")
        a.mark(once,date:today,delta:1);require(a.value(once,today)==0,"binary toggle removal")
        a.undo();require(a.value(once,today)==1,"undo prior binary edit")
        require(a.archive(counted.id),"archive counted habit")
        require(a.score(today).done==2,"archive preserves already marked current-day history")
        require(!a.habits.filter{$0.id==counted.id}.contains{a.due($0,tomorrow)},"archived habit not due tomorrow")
        let reload=RitmModel(store:StateStore(fileURL:journal));require(reload.value(once,today)==1,"native app restart persists exact journal")
        let bytes=try reload.exportBackup(), decoded=try NativeBackup.decode(bytes)
        require(decoded.habits.count==2 && decoded.logs[once.id]?[today]==1,"backup preserves standard state")
        let copy=RitmModel(store:StateStore(fileURL:root.appendingPathComponent("model-qa-copy.json")))
        require(copy.importBackup(data:bytes),"fresh native copy restores standard JSON backup")
        require(copy.value(once,today)==1,"restored habit mark retained")
        // Independent test diary for schedule migration and weekday-only series.
        let dates=RitmModel(store:StateStore(fileURL:root.appendingPathComponent("model-qa-dates.json")))
        var migration=counted;migration.id="qa-migrate";migration.startDate=yesterday;migration.target=4
        require(dates.upsert(migration)&&dates.setLog(habitID:migration.id,date:today,value:4),"prepare target migration")
        migration.target=2;require(dates.upsert(migration),"update target across historical start")
        guard let migrated=dates.habits.first(where:{$0.name==migration.name && $0.archivedAt==nil}) else {throw CocoaError(.fileReadUnknown)}
        require(migrated.id != migration.id && migrated.startDate==today,"target change preserves historical plan via new record")
        require(dates.value(migrated,today)==2,"carry today progress capped to new goal")
        var excluded=counted;excluded.id="qa-exclude";excluded.name="QA excluded day";excluded.startDate=yesterday
        require(dates.upsert(excluded)&&dates.setLog(habitID:excluded.id,date:today,value:2),"prepare new off day")
        excluded.schedule=[(RitmCalendar.weekday(today)+1)%7]
        require(dates.upsert(excluded),"update weekday schedule")
        guard let noPlan=dates.habits.first(where:{$0.name==excluded.name && $0.archivedAt==nil}) else {throw CocoaError(.fileReadUnknown)}
        require(!dates.due(noPlan,today) && dates.value(noPlan,today)==0,"new off-day habit does not gain an invisible count")
        let mon=RitmCalendar.shift(RitmCalendar.week(today),by:-7),wed=RitmCalendar.shift(mon,by:2),fri=RitmCalendar.shift(mon,by:4),sun=RitmCalendar.shift(mon,by:6),followingMon=RitmCalendar.shift(mon,by:7),followingTue=RitmCalendar.shift(mon,by:8)
        var weekday=counted;weekday.id="qa-weekdays";weekday.name="QA planned days";weekday.startDate=mon;weekday.schedule=[1,3,5];weekday.target=1
        require(dates.upsert(weekday),"weekday habit")
        for day in [mon,wed,fri] {require(dates.setLog(habitID:weekday.id,date:day,value:1),"completed planned day")}
        require(!dates.due(weekday,sun),"weekends neutral")
        require(dates.streak(weekday,asOf:sun)==3 && dates.streak(weekday,asOf:followingMon)==3,"neutral days and today's unfinished planned day keep streak")
        require(dates.streak(weekday,asOf:followingTue)==0,"missed planned day breaks streak")
        print("Native model parity checks passed: dates, targets, history, undo, archive, schedule migration, weekday streak, persistence and JSON restore.")
    }
}
