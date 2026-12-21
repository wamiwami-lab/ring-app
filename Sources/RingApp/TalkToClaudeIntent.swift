import AppIntents

/// In-process hand-off between the "Museに話す" App Intent and
/// AppState.
///
/// The intent runs inside the app process (openAppWhenRun), but on a
/// cold launch it can fire before AppState exists. In that case the
/// request is queued here and drained as soon as AppState installs
/// its handler, so an Action Button press is never lost just because
/// the app was still starting up.
@MainActor
final class TalkShortcutCenter {
    static let shared = TalkShortcutCenter()

    private var handler: (() -> Void)?
    private var pendingRequest = false

    /// Called from the intent's perform().
    func requestToggleRecording() {
        if let handler {
            handler()
        } else {
            pendingRequest = true
        }
    }

    /// Called once from AppState.init.
    func installHandler(_ handler: @escaping () -> Void) {
        self.handler = handler
        if pendingRequest {
            pendingRequest = false
            handler()
        }
    }
}

/// "Museに話す" — opens the app and toggles a voice turn:
/// first press starts recording, second press stops and sends.
/// This is the stand-in for the ring's button while the ring
/// hardware is unavailable: assign it to the Action Button,
/// Control Center, Back Tap or a Vocal Shortcut.
struct TalkToClaudeIntent: AppIntent {
    static var title: LocalizedStringResource = "Museに話す"
    static var description = IntentDescription(
        "アプリを開いてそのまま録音を開始します。もう一度実行すると録音を止めて送信します。")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        TalkShortcutCenter.shared.requestToggleRecording()
        return .result()
    }
}

struct TalkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TalkToClaudeIntent(),
            phrases: [
                "\(.applicationName)でMuseに話す",
                "\(.applicationName)のMuseに話す",
            ],
            shortTitle: "Museに話す",
            systemImageName: "mic.fill"
        )
    }
}

/// Custom URL scheme fallback for the App Shortcut above:
/// `ringapp://talk` does exactly what the intent does (toggle
/// recording). It exists because App Shortcut registration depends
/// on system indexing that has proven unreliable on the user's
/// device for the SuiteApp build (2026-12-21/22: catalog cache
/// keyed by CFBundleVersion, frozen at "1" across overwrites).
/// A URL needs no indexing: the user adds the Shortcuts app's
/// built-in "Open URL" action with this URL to any shortcut.
enum TalkLink {
    static let urlString = "ringapp://talk"

    @MainActor
    static func handle(_ url: URL) {
        guard url.scheme == "ringapp", url.host == "talk" else { return }
        TalkShortcutCenter.shared.requestToggleRecording()
    }
}
