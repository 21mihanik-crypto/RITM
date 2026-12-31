import SwiftUI

@main
struct RitmApp: App {
    @StateObject private var appearance = ShellAppearance()

    var body: some Scene {
        #if os(macOS)
        Window("Ритм", id: "main") {
            RitmRoot(appearance: appearance)
        }
        .defaultSize(width: 1120, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
        #else
        WindowGroup("Ритм") {
            RitmRoot(appearance: appearance)
        }
        #endif
    }
}

private struct RitmRoot: View {
    @ObservedObject var appearance: ShellAppearance
    @Environment(\.colorScheme) private var systemScheme

    private var background: Color {
        let dark = appearance.colorScheme.map { $0 == .dark } ?? (systemScheme == .dark)
        return dark ? Color(red: 24.0/255, green: 25.0/255, blue: 23.0/255)
                    : Color(red: 248.0/255, green: 247.0/255, blue: 244.0/255)
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            WebShell(appearance: appearance)
        }
        // The WebView occupies the platform safe area, leaving the system status bar,
        // home indicator and keyboard to the native layout.
        .preferredColorScheme(appearance.colorScheme)
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 590)
        #endif
    }
}
