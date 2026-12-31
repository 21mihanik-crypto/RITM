import SwiftUI

@main
@MainActor
struct RitmApp: App {
    @StateObject private var model = RitmModel()

    var body: some Scene {
        #if os(macOS)
        Window("Ритм", id: "main") {
            RitmRoot(model: model)
        }
        .defaultSize(width: 1120, height: 780)
        .windowResizability(.contentMinSize)
        .commands { CommandGroup(replacing: .newItem) { } }
        #else
        WindowGroup("Ритм") { RitmRoot(model: model) }
        #endif
    }
}

@MainActor
struct RitmRoot: View {
    @ObservedObject var model: RitmModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .bottom) {
            RitmPalette.canvas.ignoresSafeArea()
            #if os(macOS)
            HStack(spacing: 0) {
                RitmSidebar(model: model)
                    .frame(width: 212)
                Rectangle().fill(RitmPalette.line).frame(width: 1)
                currentScreen.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 900, minHeight: 610)
            #else
            TabView(selection: $model.tab) {
                TodayView(model: model)
                    .tabItem { Label("Сегодня", systemImage: "sun.max") }.tag(RitmTab.today)
                StatisticsView(model: model)
                    .tabItem { Label("Статистика", systemImage: "chart.bar.xaxis") }.tag(RitmTab.statistics)
                SettingsView(model: model)
                    .tabItem { Label("Настройки", systemImage: "slider.horizontal.3") }.tag(RitmTab.settings)
            }
            #endif
            if let message = model.undoMessage {
                HStack(spacing: 18) {
                    Text(message).font(.subheadline.weight(.medium)).lineLimit(2)
                    Button("Отменить") { model.undo() }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.plain)
                        .underline()
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 20).padding(.vertical, 15)
                .background(RoundedRectangle(cornerRadius: 18).fill(Color(red: 0.16, green: 0.17, blue: 0.19)))
                .shadow(color: .black.opacity(0.13), radius: 12, y: 5)
                .padding(.bottom, 18)
                #if os(iOS)
                .padding(.bottom, 54)
                #endif
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .tint(RitmPalette.accent)
        .preferredColorScheme(model.theme.colorScheme)
        .animation(.easeInOut(duration: 0.18), value: model.undoMessage)
        .onAppear {
            #if os(macOS)
            model.onJournalRead = { RitmWidgetPublisher.publish(model: $0) }
            #endif
            model.startMonitoring()
            #if os(macOS)
            RitmSmokeTest.start(model: model)
            #endif
        }
        .onDisappear { model.stopMonitoring() }
        #if os(macOS)
        .onOpenURL { url in
            guard url.scheme == "ritm", url.host == "today", url.query == nil else { return }
            model.openDate(RitmCalendar.day())
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in model.reload() }
        #endif
        .onChange(of: scenePhase) { phase in
            if phase == .active { model.reload(); model.syncCloud() }
        }
        .alert("Не удалось выполнить действие", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("Понятно", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    @ViewBuilder private var currentScreen: some View {
        switch model.tab {
        case .today: TodayView(model: model)
        case .statistics: StatisticsView(model: model)
        case .settings: SettingsView(model: model)
        }
    }
}
