import SwiftUI

@main
struct RingApp: App {
    @StateObject private var state = AppState()

    init() {
        // Defensive refresh of the App Shortcut catalog entry (the
        // documented way to force an update; see the SuiteApp side
        // investigation in unified-app NOTES, 2026-12-22).
        TalkShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .preferredColorScheme(.dark)
                // ringapp://talk — URL-scheme fallback for the App
                // Shortcut (see TalkLink in TalkToClaudeIntent.swift).
                .onOpenURL { url in
                    TalkLink.handle(url)
                }
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            MainView()
                .tabItem {
                    Label("話す", systemImage: "mic.fill")
                }

            HistoryView()
                .tabItem {
                    Label("履歴", systemImage: "clock.arrow.circlepath")
                }

            SettingsView()
                .tabItem {
                    Label("設定", systemImage: "gearshape")
                }
        }
        .tint(.orange)
    }
}
