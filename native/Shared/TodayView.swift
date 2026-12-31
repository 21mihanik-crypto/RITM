import SwiftUI

struct HabitTemplate: Identifiable {
    var name: String
    var note: String
    var icon: String
    var color: String
    var target: Int = 1
    var unit: String = ""
    var id: String { name }

    static let choices = [
        HabitTemplate(name: "Сербский", note: "10 минут практики", icon: "chat", color: "lavender"),
        HabitTemplate(name: "Прогулка", note: "15 минут на воздухе", icon: "walk", color: "sage"),
        HabitTemplate(name: "Чтение", note: "10 страниц книги", icon: "book", color: "amber"),
        HabitTemplate(name: "Вода", note: "8 стаканов за день", icon: "drop", color: "blue", target: 8, unit: "стаканов")
    ]

    func habit() -> StateStore.Habit {
        StateStore.Habit(id: UUID().uuidString, name: name, icon: icon, color: color,
                         schedule: [1,2,3,4,5,6,0], target: target, unit: unit,
                         note: note, startDate: RitmCalendar.day(Date()), archivedAt: nil)
    }
}

@MainActor
struct TodayView: View {
    @ObservedObject var model: RitmModel
    private enum SheetRoute: Identifiable {
        case create, edit(StateStore.Habit), presets
        var id: String { switch self { case .create: return "create"; case .edit(let h): return h.id; case .presets: return "presets" } }
    }
    @State private var route: SheetRoute?
    private var today: String { RitmCalendar.day(Date()) }
    private var date: String { model.selectedDate }
    private var scheduled: [StateStore.Habit] { model.habits.filter { model.due($0, date) } }
    private var done: Int { scheduled.filter { model.value($0,date) >= $0.target }.count }
    private var progress: Double { scheduled.isEmpty ? 0 : Double(done)/Double(scheduled.count) }
    private var title: String {
        if date == today { return "Сегодня" }
        if date == RitmCalendar.shift(today, by: -1) { return "Вчера" }
        return ritmDateLabel(date, format: "d MMMM")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                hero
                #if os(macOS)
                HStack(alignment: .top, spacing: 18) {
                    habitsPanel.frame(minWidth: 320, maxWidth: .infinity)
                    VStack(spacing: 14) { weekPanel; quote }.frame(width: 260)
                }
                #else
                VStack(spacing: 16) { habitsPanel; weekPanel; quote }
                #endif
            }
            #if os(macOS)
            .padding(32)
            #else
            .padding(.horizontal, 17).padding(.top, 17).padding(.bottom, 26)
            #endif
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(RitmPalette.canvas)
        .sheet(item: $route) { selection in
            switch selection {
            case .create: HabitEditorView(model: model, habit: nil)
            case .edit(let h): HabitEditorView(model: model, habit: h)
            case .presets:
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Готовые привычки").font(.title2.weight(.semibold))
                    Spacer()
                    Button("Закрыть") { route = nil }.buttonStyle(.plain)
                }
                templateList(all: true)
                Spacer(minLength: 0)
            }.padding(24)
            #if os(macOS)
            .frame(width: 430, height: 390)
            #endif
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ДНЕВНИК ПРИВЫЧЕК").font(.system(size: 10, weight: .semibold)).tracking(1.7).foregroundStyle(RitmPalette.muted)
                Text(title).font(.system(size: 43, weight: .semibold)).tracking(-2.2)
                    .foregroundStyle(RitmPalette.ink).accessibilityIdentifier("ritm.today.title")
                    .lineLimit(1).minimumScaleFactor(0.65)
                Text(ritmDateLabel(date)).font(.subheadline).foregroundStyle(RitmPalette.muted)
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                dateButton("chevron.left", "Предыдущий день", -1, disabled: date <= "1970-01-01")
                dateButton("chevron.right", "Следующий день", 1, disabled: date >= today)
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(RitmPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(RitmPalette.line))
            Button { route = .create } label: {
                #if os(macOS)
                Label("Новая привычка", systemImage: "plus")
                #else
                Image(systemName: "plus").font(.system(size: 20, weight: .medium))
                #endif
            }
            .buttonStyle(RitmPrimaryButton())
            .accessibilityLabel("Новая привычка").accessibilityIdentifier("ritm.newHabit")
        }
    }

    private func dateButton(_ icon: String, _ label: String, _ delta: Int, disabled: Bool) -> some View {
        Button { model.selectedDate = RitmCalendar.shift(date, by: delta) } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 43)
                .foregroundStyle(RitmPalette.ink.opacity(disabled ? 0.35 : 1))
        }.buttonStyle(.plain).disabled(disabled).accessibilityLabel(label)
    }

    private var hero: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("РИТМ ДНЯ  /  " + ritmDateLabel(date, format: "dd.MM"))
                    .font(.system(size: 10, weight: .semibold)).tracking(1.3)
                    .foregroundStyle(Color(red: 0.95, green: 0.78, blue: 0.64))
                Text(scheduled.isEmpty ? (model.habits.isEmpty ? "С первого шага" : "Свободный день")
                     : done == scheduled.count ? "День в ритме" : done > 0 ? "Ритм набран" : "В своём темпе")
                    .font(.system(size: 31, weight: .semibold)).tracking(-1.3)
                    .foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                Text(scheduled.isEmpty ? "Выбери привычку, с которой хочется начать." :
                     "Выполнено \(done) из \(scheduled.count) привычек.")
                    .font(.subheadline).foregroundStyle(Color.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: 7)
                Circle().trim(from: 0, to: CGFloat(progress)).stroke(Color(red: 1, green: 0.75, blue: 0.57),
                    style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    Text(scheduled.isEmpty ? "—" : "\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white)
                    Text(scheduled.isEmpty ? "НЕТ ПЛАНА" : "ЗА ДЕНЬ")
                        .font(.system(size: 8.5, weight: .medium)).tracking(0.8).foregroundStyle(.white.opacity(0.68))
                }
            }
            #if os(macOS)
            .frame(width: 132, height: 132)
            #else
            .frame(width: 94, height: 94)
            #endif
            .accessibilityLabel(scheduled.isEmpty ? "Нет плана" : "Выполнено \(Int((progress * 100).rounded())) процентов")
        }
        .padding(27).frame(minHeight: 178)
        .background(
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.17, blue: 0.19), Color(red: 0.30, green: 0.25, blue: 0.31)], startPoint: .leading, endPoint: .trailing)
                ForEach(0..<13, id: \.self) { i in
                    Ellipse().stroke(Color(red: 0.94,green: 0.73,blue: 0.62).opacity(0.10), lineWidth: 0.8)
                        .frame(width: CGFloat(300+i*20), height: CGFloat(115+i*11))
                        .rotationEffect(.degrees(-25)).offset(x: 210, y: 60)
                }
            }.clipped()
        )
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .animation(.easeInOut(duration: 0.25), value: progress)
    }

    private var habitsPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Мои привычки").font(.system(size: 22, weight: .semibold)).tracking(-0.8)
                Spacer()
                Text(scheduled.isEmpty ? "На день" : "\(done) / \(scheduled.count)")
                    .font(.caption.weight(.medium)).foregroundStyle(RitmPalette.muted)
                    .padding(.horizontal,9).padding(.vertical,5)
                    .overlay(Capsule().strokeBorder(RitmPalette.line))
            }
            if model.habits.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Image(systemName: "sunrise").font(.system(size: 24, weight: .light)).foregroundStyle(RitmPalette.accent)
                    Text("Твоя первая привычка").font(.title3.weight(.semibold))
                    Text("Начни с готового примера или создай свой.").foregroundStyle(RitmPalette.muted).font(.subheadline)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18).background(RoundedRectangle(cornerRadius: 15).fill(RitmPalette.soft))
                templateList(all: false)
            } else if scheduled.isEmpty {
                Text("На этот день нет запланированных привычек.").font(.subheadline).foregroundStyle(RitmPalette.muted)
                    .padding(.vertical, 15)
                Button("Создать привычку") { route = .create }.buttonStyle(RitmSecondaryButton())
            } else {
                ForEach(scheduled, id: \.id) { habit in
                    if habit.id != scheduled.first?.id { Divider() }
                    habitRow(habit)
                }
            }
            Divider().padding(.top, 4)
            HStack(spacing: 17) {
                Button { route = .create } label: { Label("Добавить", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(RitmPalette.accent).font(.subheadline.weight(.semibold))
                Button("Шаблоны") { route = .presets }.buttonStyle(.plain)
                    .font(.subheadline.weight(.medium)).foregroundStyle(RitmPalette.muted)
            }.padding(.vertical, 5)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .ritmCard(padding: 19)
    }

    private func templateList(all: Bool) -> some View {
        VStack(spacing: 6) {
            ForEach(Array(HabitTemplate.choices.prefix(all ? 4 : 3))) { template in
                Button {
                    if model.upsert(template.habit()) { model.selectedDate = today; route = nil }
                } label: {
                    HStack(spacing: 10) {
                        RitmIcon(icon: template.icon, color: template.color, size: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(template.name).font(.subheadline.weight(.semibold))
                            Text(template.note).font(.caption).foregroundStyle(RitmPalette.muted)
                        }
                        Spacer()
                        Image(systemName: "plus").foregroundStyle(RitmPalette.accent)
                    }.padding(9).background(RoundedRectangle(cornerRadius: 12).strokeBorder(RitmPalette.line))
                }.buttonStyle(.plain)
                    .disabled(model.habits.contains { $0.name == template.name && $0.archivedAt == nil })
            }
        }
    }

    private func habitRow(_ h: StateStore.Habit) -> some View {
        let count = model.value(h,date)
        let complete = count >= h.target
        return HStack(spacing: 10) {
            Button { route = .edit(h) } label: {
                HStack(spacing: 11) {
                    RitmIcon(icon: h.icon, color: h.color)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(h.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(RitmPalette.ink)
                        Text(h.target > 1 ? "\(count) из \(h.target) \(h.unit)" : (h.note.isEmpty ? "Один раз в день" : h.note))
                            .font(.caption).foregroundStyle(RitmPalette.muted).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.buttonStyle(.plain).accessibilityLabel("Настроить \(h.name)")
            if h.target > 1 && count > 0 {
                Button { model.mark(h,date: date,delta: -1) } label: {
                    Image(systemName: "minus").font(.system(size: 16, weight: .medium)).frame(width: 36,height: 44)
                }.buttonStyle(.plain).accessibilityLabel("Убавить \(h.name)")
            }
            Button { model.mark(h,date: date,delta: 1) } label: {
                Image(systemName: complete ? "checkmark" : "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(complete ? RitmPalette.canvas : RitmPalette.ink)
                    .frame(width: 45,height: 45)
                    .background(Circle().fill(complete ? RitmPalette.ink : RitmPalette.soft))
                    .overlay(Circle().strokeBorder(complete ? RitmPalette.ink : RitmPalette.line))
            }.buttonStyle(.plain).disabled(h.target > 1 && complete)
                .accessibilityLabel(complete ? "Выполнено: \(h.name)" : "Отметить: \(h.name)")
        }.padding(.vertical, 3)
    }

    private var weekPanel: some View {
        let weekday = Calendar.current.component(.weekday, from: RitmCalendar.from(date))
        let monday = RitmCalendar.shift(date, by: -((weekday+5)%7))
        let days = (0..<7).map { RitmCalendar.shift(monday, by: $0) }
        let counts = days.filter {$0 <= today}.map { day in
            let due = model.habits.filter { model.due($0,day) }
            return (total: due.count, done: due.filter{model.value($0,day) >= $0.target}.count)
        }
        let total = counts.reduce(0) {$0+$1.total}
        let complete = counts.reduce(0) {$0+$1.done}
        let full = counts.filter {$0.total > 0 && $0.total == $0.done}.count
        return VStack(alignment: .leading, spacing: 13) {
            HStack { Text("Пульс недели").font(.system(size: 20,weight:.semibold)); Spacer(); Image(systemName: "waveform.path") }
            HStack(spacing: 1) {
                ForEach(days, id: \.self) { day in
                    let due = model.habits.filter { model.due($0,day) }
                    let done = due.filter{model.value($0,day) >= $0.target}.count
                    Button { model.openDate(day) } label: {
                        VStack(spacing: 6) {
                            Text(ritmDateLabel(day,format:"EE")).font(.system(size:10)).foregroundStyle(RitmPalette.muted)
                            Text(ritmDateLabel(day,format:"d")).font(.caption.weight(.semibold))
                                .frame(width: 28,height:28)
                                .background(Circle().fill(!due.isEmpty && done == due.count && day <= today ? RitmPalette.completed : done>0 ? Color.orange.opacity(0.3) : RitmPalette.soft))
                                .overlay(Circle().strokeBorder(day == date ? RitmPalette.accent : Color.clear))
                        }.frame(maxWidth: .infinity)
                    }.buttonStyle(.plain).disabled(day > today)
                }
            }
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text(total == 0 ? "—" : "\(Int((Double(complete)*100/Double(total)).rounded()))%").font(.system(size:29,weight:.semibold,design:.rounded))
                    Text("выполнено").font(.caption).foregroundStyle(RitmPalette.muted)
                }
                Spacer()
                VStack(alignment:.leading,spacing:4) {
                    Text("\(full)").font(.system(size:29,weight:.semibold,design:.rounded))
                    Text("полных дней").font(.caption).foregroundStyle(RitmPalette.muted)
                }
            }
            Divider()
            Button { model.tab = .statistics } label: { Label("Вся статистика",systemImage:"chart.bar.xaxis") }
                .buttonStyle(.plain).font(.subheadline.weight(.medium)).foregroundStyle(RitmPalette.accent)
        }.ritmCard(padding:17)
    }

    private var quote: some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:"sparkle").font(.system(size:20)).foregroundStyle(RitmPalette.accent)
            VStack(alignment:.leading,spacing:5) {
                Text("Маленький шаг тоже считается.").font(.subheadline.weight(.medium))
                Text("Заметка Ритма").font(.caption).foregroundStyle(RitmPalette.muted)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.ritmCard(padding:16)
    }
}

// Identifiable adapter preserves the stable record ID for SwiftUI sheet presentation.
extension StateStore.Habit: Identifiable {}
