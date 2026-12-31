import SwiftUI

/// Month-based habit insights. The calendar uses the same date/schedule rules
/// as the Today view, including neutral days and historical archived habits.
@MainActor
struct StatisticsView: View {
    @ObservedObject var model: RitmModel
    @State private var month = String(RitmCalendar.day().prefix(7)) + "-01"
    @State private var habitID = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct DayMetric: Identifiable {
        let id: String
        let due: Int
        let done: Int
        let hasProgress: Bool
        let future: Bool
        var complete: Bool { due > 0 && done == due }
    }

    private var today: String { RitmCalendar.day() }
    private var currentMonth: String { String(today.prefix(7)) + "-01" }
    private var selectedHabit: StateStore.Habit? { model.habits.first { $0.id == habitID } }
    private var includedHabits: [StateStore.Habit] { selectedHabit.map { [$0] } ?? model.habits }
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .current
        return value
    }
    private var weekdays: [String] { ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"] }
    private var leadingDays: Int { (calendar.component(.weekday, from: RitmCalendar.from(month)) + 5) % 7 }
    private var green: Color { Color(red: 0.40, green: 0.56, blue: 0.43) }
    private var amber: Color { Color(red: 0.76, green: 0.48, blue: 0.24) }
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(minimum: 0), spacing: 3), count: 7) }

    private var monthDays: [DayMetric] {
        let date = RitmCalendar.from(month)
        let count = calendar.range(of: .day, in: .month, for: date)?.count ?? 28
        let habits = includedHabits
        let today = self.today
        return (0..<count).map { offset in
            let day = RitmCalendar.shift(month, by: offset)
            guard day <= today else { return DayMetric(id: day, due: 0, done: 0, hasProgress: false, future: true) }
            let scheduled = habits.filter { model.due($0, day) }
            let values = scheduled.map { (model.value($0, day), $0.target) }
            return DayMetric(id: day,
                             due: scheduled.count,
                             done: values.filter { $0.0 >= $0.1 }.count,
                             hasProgress: values.contains { $0.0 > 0 },
                             future: false)
        }
    }

    var body: some View {
        let metrics = monthDays
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                summary(metrics)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        calendarPanel(metrics).frame(minWidth: 420, maxWidth: .infinity)
                        streakPanel.frame(minWidth: 275, idealWidth: 310, maxWidth: 370)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        calendarPanel(metrics)
                        streakPanel
                    }
                }
            }
            .frame(maxWidth: 1160, alignment: .leading)
            #if os(macOS)
            .padding(30)
            #else
            .padding(.horizontal, 12)
            .padding(.vertical, 20)
            #endif
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onChange(of: model.habits.map(\.id)) { ids in
            if !habitID.isEmpty && !ids.contains(habitID) { habitID = "" }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("ВАШ ПРОГРЕСС")
                .font(.caption2.weight(.bold))
                .tracking(1.8)
                .foregroundColor(RitmPalette.muted)
                .accessibilityHidden(true)
            Text("Статистика")
                .font(.system(.largeTitle, design: .default).weight(.semibold))
                .foregroundColor(RitmPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Text("История маленьких шагов.")
                .font(.subheadline)
                .foregroundColor(RitmPalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func summary(_ metrics: [DayMetric]) -> some View {
        let total = metrics.reduce(0) { $0 + $1.due }
        let done = metrics.reduce(0) { $0 + $1.done }
        let full = metrics.filter(\.complete).count
        let percent = total > 0 ? "\(Int((Double(done) / Double(total) * 100).rounded()))%" : "—"
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                metricTile("Выполнено", value: "\(done)", detail: "из \(total) запланированных", symbol: "checkmark.circle.fill")
                metricTile("Ритм месяца", value: percent, detail: "от запланированного", symbol: "chart.bar.fill")
                metricTile("Полные дни", value: "\(full)", detail: "всё по плану", symbol: "calendar.badge.checkmark")
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                metricTile("Выполнено", value: "\(done)", detail: "из \(total) по плану", symbol: "checkmark.circle.fill")
                metricTile("Ритм месяца", value: percent, detail: "от плана", symbol: "chart.bar.fill")
                metricTile("Полные дни", value: "\(full)", detail: "всё по плану", symbol: "calendar.badge.checkmark")
            }
        }
    }

    private func metricTile(_ title: String, value: String, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(green)
                .accessibilityHidden(true)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(RitmPalette.muted)
                .lineLimit(2)
            Text(value)
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundColor(RitmPalette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Text(detail)
                .font(.caption2)
                .foregroundColor(RitmPalette.muted)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 111, alignment: .topLeading)
        .padding(12)
        .background(RitmPalette.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(RitmPalette.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func calendarPanel(_ metrics: [DayMetric]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Календарь")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(RitmPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                monthButton("chevron.left", label: "Предыдущий месяц", enabled: month > "1970-01-01", step: -1)
                monthButton("chevron.right", label: "Следующий месяц", enabled: month < currentMonth, step: 1)
            }
            Text(monthTitle)
                .font(.title2.weight(.semibold))
                .foregroundColor(RitmPalette.ink)
                .accessibilityAddTraits(.isHeader)

            // A native menu accommodates both a tiny screen and a long habit list.
            Menu {
                Button { habitID = "" } label: {
                    if habitID.isEmpty { Label("Все привычки", systemImage: "checkmark") }
                    else { Text("Все привычки") }
                }
                ForEach(model.habits, id: \.id) { habit in
                    Button { habitID = habit.id } label: {
                        let title = habit.name + (habit.archivedAt != nil ? " · Архив" : "")
                        if habitID == habit.id { Label(title, systemImage: "checkmark") }
                        else { Text(title) }
                    }
                }
            } label: {
                HStack(spacing: 9) {
                    if let selectedHabit {
                        Image(systemName: RitmPalette.symbol(selectedHabit.icon))
                            .foregroundColor(RitmPalette.color(selectedHabit.color))
                    } else {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .foregroundColor(RitmPalette.muted)
                    }
                    Text(selectedHabit?.name ?? "Все привычки")
                        .lineLimit(1)
                        .foregroundColor(RitmPalette.ink)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(RitmPalette.muted)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(RitmPalette.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            #endif
            .accessibilityLabel("Фильтр привычек")
            .accessibilityValue(selectedHabit?.name ?? "Все привычки")

            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(weekdays, id: \.self) { name in
                    Text(name.uppercased())
                        .foregroundColor(RitmPalette.muted)
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                ForEach(0..<leadingDays, id: \.self) { _ in
                    Color.clear.frame(minHeight: 44).accessibilityHidden(true)
                }
                ForEach(metrics) { day in
                    dayCell(day)
                }
            }
            legend
            Text("Нажмите на день, чтобы открыть его отметки.")
                .font(.caption)
                .foregroundColor(RitmPalette.muted)
        }
        .ritmCard(padding: 12)
    }

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.calendar = calendar
        formatter.dateFormat = "LLLL yyyy"
        return formatter.string(from: RitmCalendar.from(month)).capitalized
    }

    private func monthButton(_ symbol: String, label: String, enabled: Bool, step: Int) -> some View {
        Button {
            guard enabled, let date = calendar.date(byAdding: .month, value: step, to: RitmCalendar.from(month)) else { return }
            month = String(RitmCalendar.day(date).prefix(7)) + "-01"
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(RitmPalette.ink)
                .frame(width: 44, height: 44)
                .background(RitmPalette.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        .accessibilityLabel(label)
    }

    private func cellColor(_ day: DayMetric) -> Color {
        if day.future { return Color.clear }
        if day.due == 0 { return RitmPalette.soft.opacity(0.7) }
        if day.complete { return green.opacity(colorScheme == .dark ? 0.48 : 0.24) }
        if day.hasProgress { return amber.opacity(colorScheme == .dark ? 0.33 : 0.19) }
        return RitmPalette.soft
    }

    private func dayCell(_ day: DayMetric) -> some View {
        let isToday = day.id == today
        return Button {
            model.openDate(day.id)
        } label: {
            VStack(spacing: 3) {
                Text(String(Int(day.id.suffix(2)) ?? 1))
                    .font(.system(.subheadline, design: .rounded).weight(isToday ? .bold : .medium))
                    .monospacedDigit()
                    .foregroundColor(day.future ? RitmPalette.muted.opacity(0.55) : RitmPalette.ink)
                    .lineLimit(1).minimumScaleFactor(0.55)
                if day.future {
                    Color.clear.frame(width: 10, height: 12).accessibilityHidden(true)
                } else if day.due == 0 {
                    Image(systemName: "circle")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundColor(RitmPalette.muted)
                        .accessibilityHidden(true)
                } else if day.complete {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(colorScheme == .dark ? Color(red: 0.78, green: 0.94, blue: 0.80) : Color(red: 0.21, green: 0.40, blue: 0.25))
                        .accessibilityHidden(true)
                } else if day.hasProgress {
                    Text(day.done > 0 ? "\(day.done)/\(day.due)" : "◐")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(colorScheme == .dark ? Color(red: 1, green: 0.78, blue: 0.55) : Color(red: 0.55, green: 0.32, blue: 0.12))
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(RitmPalette.muted)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .padding(.vertical, 2)
            .background(cellColor(day), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isToday ? RitmPalette.ink : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(day.future)
        .accessibilityLabel(dayLabel(day))
        .accessibilityHint(day.future ? "Будущий день" : "Открыть привычки за этот день")
    }

    private func dayLabel(_ day: DayMetric) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.calendar = calendar
        formatter.dateFormat = "d MMMM, EEEE"
        let label = formatter.string(from: RitmCalendar.from(day.id)) + (day.id == today ? ", сегодня" : "")
        if day.future { return label + ", впереди" }
        if day.due == 0 { return label + ", нет плана" }
        if day.complete { return label + ", выполнено всё: \(day.done) из \(day.due)" }
        if day.hasProgress && day.done == 0 { return label + ", есть частичный прогресс" }
        return label + ", выполнено \(day.done) из \(day.due)"
    }

    private var legend: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], alignment: .leading, spacing: 7) {
            legendItem("Нет плана", symbol: "circle", tint: RitmPalette.muted)
            legendItem("Без отметки", symbol: "minus", tint: RitmPalette.muted)
            legendItem("Часть", symbol: "circle.lefthalf.filled", tint: amber)
            legendItem("Всё выполнено", symbol: "checkmark", tint: green)
        }
        .accessibilityElement(children: .combine)
    }

    private func legendItem(_ title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(tint)
                .accessibilityHidden(true)
            Text(title).font(.caption2).foregroundColor(RitmPalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var streakPanel: some View {
        let active = model.habits.filter { $0.startDate <= today && ($0.archivedAt == nil || ($0.archivedAt ?? "") > today) }
        let ranked = active.map { (habit: $0, streak: model.streak($0, asOf: today)) }.sorted {
            if $0.streak != $1.streak { return $0.streak > $1.streak }
            return $0.habit.name.localizedCaseInsensitiveCompare($1.habit.name) == .orderedAscending
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Текущие серии")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(RitmPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Image(systemName: "flame.fill").foregroundColor(amber).accessibilityHidden(true)
            }
            Text("Дни отдыха серию не прерывают. Считаются только дни по расписанию.")
                .font(.subheadline)
                .foregroundColor(RitmPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            if ranked.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "leaf.fill").font(.system(size: 26)).foregroundColor(green)
                    Text("Серии появятся после первой привычки.")
                        .font(.subheadline)
                        .foregroundColor(RitmPalette.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            } else {
                VStack(spacing: 0) {
                    ForEach(ranked.indices, id: \.self) { index in
                        let item = ranked[index]
                        if index > 0 { Divider().overlay(RitmPalette.line) }
                        HStack(spacing: 10) {
                            Image(systemName: RitmPalette.symbol(item.habit.icon))
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(RitmPalette.color(item.habit.color))
                                .frame(width: 40, height: 40)
                                .background(RitmPalette.color(item.habit.color).opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.habit.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(RitmPalette.ink)
                                Text(scheduleText(item.habit.schedule))
                                    .font(.caption2)
                                    .foregroundColor(RitmPalette.muted)
                            }
                            Spacer(minLength: 5)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("\(item.streak)")
                                    .font(.system(.title2, design: .rounded).weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundColor(item.streak > 0 ? RitmPalette.ink : RitmPalette.muted)
                                    .lineLimit(1).minimumScaleFactor(0.65)
                                Text(dayWord(item.streak))
                                    .font(.caption2).foregroundColor(RitmPalette.muted)
                            }
                        }
                        .frame(minHeight: 54)
                        .padding(.vertical, 5)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .ritmCard(padding: 12)
    }

    private func dayWord(_ value: Int) -> String {
        if (11...14).contains(value % 100) { return "дней" }
        switch value % 10 { case 1: return "день"; case 2...4: return "дня"; default: return "дней" }
    }

    private func scheduleText(_ schedule: [Int]) -> String {
        if schedule.count == 7 { return "Каждый день" }
        let standard = [1, 2, 3, 4, 5, 6, 0]
        let labels = ["Вс", "Пн", "Вт", "Ср", "Чт", "Пт", "Сб"]
        return standard.filter { schedule.contains($0) }.map { labels[$0] }.joined(separator: " · ")
    }
}
