import Foundation
import SwiftUI

enum RitmTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: return "Авто"; case .light: return "Светлая"; case .dark: return "Тёмная" } }
    var colorScheme: ColorScheme? { switch self { case .system: return nil; case .light: return .light; case .dark: return .dark } }
}
enum RitmTab: Hashable { case today, statistics, settings }

enum RitmCalendar {
    private static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .current; value.firstWeekday = 2
        return value
    }
    static func day(_ date: Date = Date()) -> String {
        let c = calendar.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }
    static func from(_ string: String) -> Date {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, StateStore.validDate(string),
              let date = calendar.date(from: DateComponents(year: parts[0],month: parts[1],day: parts[2],hour: 12)) else { return Date() }
        return date
    }
    static func shift(_ date: String, by count: Int) -> String {
        day(calendar.date(byAdding: .day,value: count,to: from(date)) ?? from(date))
    }
    static func weekday(_ date: String) -> Int { calendar.component(.weekday, from: from(date)) - 1 }
    static func week(_ date: String) -> String { shift(date, by: -((weekday(date) + 6) % 7)) }
    static func month(_ date: String, by count: Int) -> String {
        let start = String(date.prefix(7)) + "-01"
        return day(calendar.date(byAdding: .month,value: count,to: from(start)) ?? from(start))
    }
}
struct RitmScore {
    var list: [StateStore.Habit]
    var total: Int
    var done: Int
    var pct: Int
}

@MainActor
final class RitmModel: ObservableObject {
    @Published private(set) var habits: [StateStore.Habit] = []
    @Published private(set) var logs: [String: [String: Int]] = [:]
    @Published private(set) var version = 0
    @Published var selectedDate = RitmCalendar.day()
    @Published var tab: RitmTab = .today
    @Published var error: String?
    @Published private(set) var undoMessage: String?
    @Published var theme: RitmTheme {
        didSet { if !RitmSmokeTest.enabled { UserDefaults.standard.set(theme.rawValue, forKey: "ritm.native.theme") } }
    }
    @Published private(set) var cloud = RitmCloudStatus()
    var cloudStatus: RitmCloudStatus { cloud }
    #if os(macOS)
    var onJournalRead: ((RitmModel) -> Void)?
    #endif
    private let store: StateStore
    private let dataController: NativeDataController
    private var undoEntry: (String,String,Int,Int)?
    private var previousToday = RitmCalendar.day()

    init(store: StateStore? = nil) {
        let chosen = store ?? (RitmSmokeTest.dataRoot.map { StateStore(fileURL: $0.appendingPathComponent("journal.json")) } ?? StateStore.shared)
        self.store = chosen
        theme = RitmSmokeTest.enabled ? .light : (RitmTheme(rawValue: UserDefaults.standard.string(forKey: "ritm.native.theme") ?? "") ?? .system)
        dataController = NativeDataController(store: chosen, dataRoot: RitmSmokeTest.dataRoot, enabled: !RitmSmokeTest.enabled)
        cloud = dataController.cloudStatus
        dataController.onStatus = { [weak self] value in self?.cloud = value }
        dataController.onChange = { [weak self] in self?.reload() }
        reload()
    }
    private struct Wire: Decodable { var version: Int; var habits: [StateStore.Habit]; var logs: [String: [String: Int]] }
    private struct Op: Encodable {
        var kind: String
        var habit: StateStore.Habit? = nil
        var habitId: String? = nil
        var date: String? = nil
        var value: Int? = nil
        var state: StateStore.Contents? = nil
    }
    private struct Request: Encodable { var accountScope: String; var baseVersion: Int?; var ops: [Op] }
    private func consume(_ packet: [String: Any]) -> Bool {
        guard packet["status"] as? Int == 200,
              let body = packet["body"] as? String,
              let result = try? JSONDecoder().decode(Wire.self, from: Data(body.utf8)) else {
            if let body = packet["body"] as? String, let decoded = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any], let message = decoded["error"] as? String { error = message }
            else { error = "Не удалось открыть или сохранить дневник." }
            return false
        }
        version = result.version; habits = result.habits; logs = result.logs
        #if os(macOS)
        onJournalRead?(self)
        #endif
        return true
    }
    @discardableResult func reload() -> Bool {
        let result = consume(store.handle(path: "/api/state", method: "GET", body: nil))
        let today = RitmCalendar.day()
        if previousToday != today && selectedDate == previousToday { selectedDate = today }
        previousToday = today
        return result
    }
    @discardableResult private func apply(_ ops: [Op], baseVersion: Int? = nil) -> Bool {
        do {
            let encoded = try JSONEncoder().encode(Request(accountScope: StateStore.scope, baseVersion: baseVersion, ops: ops))
            let result = consume(store.handle(path: "/api/ops", method: "POST", body: String(decoding: encoded, as: UTF8.self)))
            if result { dataController.synchronize() }
            return result
        } catch { self.error = "Не удалось подготовить изменение."; return false }
    }
    func openDate(_ day: String) {
        guard StateStore.validDate(day), day <= RitmCalendar.day() else { return }
        selectedDate = day; tab = .today
    }
    func value(_ habit: StateStore.Habit, _ day: String) -> Int { logs[habit.id]?[day] ?? 0 }
    func due(_ habit: StateStore.Habit, _ day: String) -> Bool {
        day >= habit.startDate && (habit.archivedAt.map { day < $0 } ?? true)
            && habit.schedule.contains(RitmCalendar.weekday(day))
    }
    func score(_ day: String) -> RitmScore {
        let list = habits.filter { due($0, day) }
        let done = list.filter { value($0,day) >= $0.target }.count
        return RitmScore(list: list,total: list.count,done: done,pct: list.isEmpty ? 0 : Int((Double(done) * 100 / Double(list.count)).rounded()))
    }
    func streak(_ habit: StateStore.Habit, asOf: String) -> Int {
        guard !habit.schedule.isEmpty else { return 0 }
        var day = asOf, count = 0, checked = 0
        // Bound scanning even for malformed dates and centuries-old imported journals.
        while day >= habit.startDate && checked < 90_000 {
            if due(habit,day) {
                if value(habit,day) >= habit.target { count += 1 }
                else if day != asOf { break }
            }
            checked += 1
            let previous = RitmCalendar.shift(day,by: -1)
            if previous >= day || !StateStore.validDate(previous) { break }
            day = previous
        }
        return count
    }
    @discardableResult func upsert(_ habit: StateStore.Habit) -> Bool {
        if let old = habits.first(where: { $0.id == habit.id }), old.archivedAt != nil {
            error = "Архивную привычку нельзя изменить. Создай новую, чтобы сохранить историю."; return false
        }
        if let old = habits.first(where: { $0.id == habit.id }), old.startDate < RitmCalendar.day(),
           old.target != habit.target || Set(old.schedule) != Set(habit.schedule) {
            guard habits.count < 240 else { error = "Достигнут предел привычек."; return false }
            var archived = old; archived.archivedAt = RitmCalendar.day()
            var next = habit; next.id = UUID().uuidString.lowercased(); next.startDate = RitmCalendar.day(); next.archivedAt = nil
            let oldValue = value(old,RitmCalendar.day())
            var changes = [Op(kind:"upsertHabit",habit:archived), Op(kind:"upsertHabit",habit:next)]
            if oldValue > 0 && due(next,RitmCalendar.day()) { changes.append(Op(kind:"setLog",habitId:next.id,date:RitmCalendar.day(),value:min(oldValue,next.target))) }
            return apply(changes)
        }
        var changes = [Op(kind: "upsertHabit", habit: habit)]
        if let old = habits.first(where: { $0.id == habit.id }),
           value(old,RitmCalendar.day()) > habit.target {
            changes.append(Op(kind:"setLog",habitId:habit.id,date:RitmCalendar.day(),value:habit.target))
        }
        return apply(changes)
    }
    @discardableResult func setLog(habitID: String, date: String, value: Int) -> Bool {
        guard StateStore.validDate(date), date <= RitmCalendar.day(), let h = habits.first(where: {$0.id == habitID}), due(h,date), (0...1_000_000).contains(value) else { return false }
        return apply([Op(kind:"setLog",habitId:habitID,date:date,value:value)])
    }
    func mark(_ habit: StateStore.Habit, date: String, delta: Int) {
        guard let current = habits.first(where: { $0.id == habit.id }), due(current,date), date <= RitmCalendar.day() else { return }
        let old = value(current,date)
        let target = current.target == 1 && delta > 0 ? (old == 0 ? 1 : 0) : max(0,min(current.target,old+delta))
        guard target != old, setLog(habitID: current.id,date: date,value: target) else { return }
        undoEntry = (habit.id,date,old,target); undoMessage = "Отметка изменена"
    }
    func undo() {
        guard let (id,day,previous,applied) = undoEntry else { return }
        guard (logs[id]?[day] ?? 0) == applied else { undoEntry = nil; undoMessage = nil; error = "Отметка уже изменилась на другом устройстве."; return }
        if setLog(habitID:id,date:day,value:previous) { undoEntry = nil; undoMessage = nil }
    }
    @discardableResult func archive(_ habitID: String, date: String = RitmCalendar.day()) -> Bool {
        guard var habit = habits.first(where: { $0.id == habitID }), habit.archivedAt == nil else { return false }
        let until = value(habit,date) > 0 ? RitmCalendar.shift(date,by:1) : date
        habit.archivedAt = max(habit.startDate,until)
        return apply([Op(kind:"upsertHabit",habit:habit)])
    }
    @discardableResult func restore(_ habitID: String) -> Bool {
        guard var habit = habits.first(where: { $0.id == habitID }), habit.archivedAt != nil else { return false }
        guard habits.count < 240 else { error = "Достигнут предел привычек."; return false }
        habit.id = UUID().uuidString.lowercased(); habit.startDate = RitmCalendar.day(); habit.archivedAt = nil
        return apply([Op(kind:"upsertHabit",habit:habit)])
    }
    func exportBackup() throws -> Data { try NativeBackup.encode(habits: habits,logs:logs) }
    @discardableResult func importBackup(data: Data) -> Bool {
        do {
            let decoded = try NativeBackup.decode(data)
            let okay = apply([Op(kind:"replaceState",state:decoded)],baseVersion:version)
            if okay { undoEntry = nil; undoMessage = nil; selectedDate = RitmCalendar.day() }
            return okay
        } catch { self.error = "Не удалось прочитать JSON-копию Ритма."; return false }
    }
    func connectCloudFolder(_ url: URL) { dataController.connectFolder(url) }
    func disconnectCloudFolder() { dataController.disconnect() }
    func syncCloud() { dataController.synchronize() }
    func startMonitoring() { reload(); dataController.startMonitoring() }
    func stopMonitoring() { dataController.stopMonitoring() }
}
