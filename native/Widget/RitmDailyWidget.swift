import SwiftUI
import WidgetKit

private struct DailyEntry: TimelineEntry {
    let date: Date
    let day: RitmWidgetSnapshot.Day?
    let state: Status
    enum Status { case ready, firstLaunch, expired, example }

    static func example(at date: Date) -> Self {
        let day = RitmWidgetSnapshot.Day(key: RitmWidgetSnapshot.dayKey(date, calendar: RitmWidgetSnapshot.calendar()),
            total: 3, done: 1, rows: [
                .init(name: "Прогулка", icon: "walk", color: "sage", value: 1, target: 1),
                .init(name: "Читать", icon: "book", color: "amber", value: 8, target: 20),
                .init(name: "Вода", icon: "drop", color: "blue", value: 0, target: 6)])
        return Self(date: date, day: day, state: .example)
    }
}

private struct DailyProvider: TimelineProvider {
    func placeholder(in context: Context) -> DailyEntry { .example(at: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (DailyEntry) -> Void) {
        let now = Date()
        completion(context.isPreview ? .example(at: now) : entry(at: now, snapshot: load()))
    }
    private func load() -> RitmWidgetSnapshot? { try? RitmWidgetSnapshotStore.live().read() }
    private func entry(at date: Date, snapshot: RitmWidgetSnapshot?) -> DailyEntry {
        let day = snapshot?.day(at: date)
        return .init(date: date, day: day, state: day != nil ? .ready : (snapshot == nil ? .firstLaunch : .expired))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyEntry>) -> Void) {
        let now = Date(), calendar = RitmWidgetSnapshot.calendar(), snapshot = load()
        let today = calendar.startOfDay(for: now)
        var entries = [entry(at: now, snapshot: snapshot)]
        // Include local midnights in the timeline itself. Yesterday's marks never get shown as
        // today's simply because macOS deferred a refresh. DST days can be 23 or 25 hours.
        if entries[0].day != nil {
            for offset in 1...RitmWidgetSnapshot.horizon {
                guard let next = calendar.date(byAdding: .day, value: offset, to: today) else { break }
                let e = entry(at: next, snapshot: snapshot)
                entries.append(e)
                if e.day == nil { break }
            }
        }
        let after = calendar.date(byAdding: .hour, value: 2, to: now) ?? now.addingTimeInterval(7200)
        completion(Timeline(entries: entries, policy: .after(after)))
    }
}

private struct DailyView: View {
    let entry: DailyEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var paper: Color { dark ? Color(red: 0.12, green: 0.13, blue: 0.12) : Color(red: 0.975, green: 0.966, blue: 0.940) }
    private var sage: Color { dark ? Color(red: 0.64, green: 0.80, blue: 0.66) : Color(red: 0.28, green: 0.45, blue: 0.32) }
    private var emptyTitle: String {
        switch entry.state {
        case .firstLaunch: return "Открой Ритм"
        case .expired: return "Обнови план"
        default: return "День без плана"
        }
    }
    private var emptyHint: String {
        switch entry.state {
        case .firstLaunch: return "Твой план появится здесь."
        case .expired: return "Открой трекер, чтобы увидеть привычки."
        default: return "На сегодня нет запланированных привычек."
        }
    }
    var body: some View {
        Group {
            if #available(macOS 14.0, *) {
                layout.containerBackground(for: .widget) { paper }
            } else {
                layout.padding(14).background(paper)
            }
        }
        .widgetURL(URL(string: "ritm://today"))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Открывает сегодняшний день в Ритме")
    }
    private var layout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "waveform.path").font(.system(size: 11, weight: .semibold)).foregroundStyle(sage)
                Text("РИТМ").font(.system(size: 10, weight: .bold)).tracking(1.25)
                Spacer(minLength: 4)
                if entry.state == .example {
                    Text("ПРИМЕР").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                } else {
                    Text(entry.date, format: Date.FormatStyle().day().month(.abbreviated).locale(Locale(identifier: "ru_RU")))
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            if let day = entry.day, day.total > 0 {
                if family == .systemSmall {
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        Text("\(day.percent)%").font(.system(size: 31, weight: .semibold, design: .rounded))
                            .monospacedDigit().minimumScaleFactor(0.65).lineLimit(1).privacySensitive()
                        Spacer(minLength: 0)
                        ring(day, size: 32)
                    }
                    Text("\(day.done) из \(day.total) готово").font(.system(size: 12, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.72).foregroundStyle(.secondary).privacySensitive()
                } else {
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(day.percent)%").font(.system(size: 33, weight: .semibold, design: .rounded))
                                .monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                            Text("\(day.done) из \(day.total) готово").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                        }.frame(maxWidth: 98, alignment: .leading).privacySensitive()
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(day.rows.enumerated()), id: \.offset) { pair in rowView(pair.element) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: .infinity)
                }
            } else {
                Spacer(minLength: 0)
                Image(systemName: "leaf").font(.system(size: 19, weight: .light)).foregroundStyle(sage)
                VStack(alignment: .leading, spacing: 3) {
                    Text(emptyTitle).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.75)
                    Text(emptyHint).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func ring(_ day: RitmWidgetSnapshot.Day, size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(sage.opacity(0.15), lineWidth: 3)
            Circle().trim(from: 0, to: CGFloat(day.done) / CGFloat(day.total))
                .stroke(sage, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: day.done == day.total ? "checkmark" : "leaf")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(sage)
        }.frame(width: size, height: size).accessibilityHidden(true).privacySensitive()
    }
    private func rowView(_ row: RitmWidgetSnapshot.Row) -> some View {
        HStack(spacing: 6) {
            Image(systemName: row.completed ? "checkmark.circle.fill" : Self.symbol(row.icon))
                .font(.system(size: 12, weight: .medium)).frame(width: 16)
                .foregroundStyle(row.completed ? sage : Color.secondary)
                .accessibilityHidden(true)
            Text(row.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 1)
            if row.target > 1 {
                Text("\(row.value)/\(row.target)").font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.65)
            }
        }.privacySensitive()
    }
    private static func symbol(_ key: String) -> String {
        switch key {
        case "walk": return "figure.walk"
        case "book": return "book"
        case "drop": return "drop"
        case "moon": return "moon.stars"
        case "coffee": return "cup.and.saucer"
        case "chat": return "bubble.left.and.bubble.right"
        case "target": return "target"
        default: return "leaf"
        }
    }
}

@main struct RitmDailyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: RitmWidgetSnapshot.kind, provider: DailyProvider()) { entry in DailyView(entry: entry) }
            .configurationDisplayName("Ритм · Сегодня")
            .description("Прогресс дня и ближайшие привычки. Нажми, чтобы открыть свой трекер.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
