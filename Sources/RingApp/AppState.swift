import Foundation
import Speech

/// One finished turn, kept in the in-app history.
struct Turn: Codable, Identifiable {
    let id: UUID
    let date: Date
    let userText: String
    let replyText: String
    /// The bridge was unreachable, so the reply is the built-in mock.
    let usedMock: Bool
    /// Playback route: true = JARVIS PCM from the bridge, false = iOS TTS.
    let usedJarvisAudio: Bool
}

/// Pipeline phase for the main screen's status display.
enum Phase: Equatable {
    case idle
    case recording
    case transcribing
    case waitingBridge
    case playing
    case error(String)
}

/// Owns the whole turn pipeline:
///   PTT press -> record (AudioInputSource) -> transcribe (Speech)
///   -> bridge (BridgeClient, mock fallback) -> play reply (ReplyPlayer)
/// and the persisted turn history.
@MainActor
final class AppState: ObservableObject {
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var turns: [Turn] = []
    @Published private(set) var lastTranscript: String?
    @Published private(set) var micGranted = false
    @Published private(set) var speechGranted = false

    private let input: AudioInputSource = MicrophoneInput()
    private let transcriber = SpeechTranscriber()
    private let bridge = BridgeClient()
    private let player = ReplyPlayer()

    private static let turnsDefaultsKey = "turns.v1"

    init() {
        loadTurns()
    }

    // MARK: - Permissions

    func requestPermissions() async {
        micGranted = await MicrophoneInput.requestPermission()
        speechGranted = await SpeechTranscriber.requestAuthorization() == .authorized
    }

    var permissionsOK: Bool { micGranted && speechGranted }

    // MARK: - PTT

    func beginRecording() {
        guard phase == .idle else { return }
        do {
            try input.startRecording()
            phase = .recording
        } catch {
            phase = .error(error.localizedDescription)
        }
    }

    func finishRecordingAndSend() {
        guard phase == .recording else { return }
        guard let fileURL = input.stopRecording() else {
            phase = .idle
            return
        }
        phase = .transcribing
        Task {
            do {
                let text = try await transcriber.transcribe(fileURL: fileURL)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    phase = .error("聞き取れませんでした。もう一度お試しください。")
                    return
                }
                lastTranscript = text
                phase = .waitingBridge
                let response = await bridge.sendTurn(text: text)
                phase = .playing
                let kind = player.play(response) { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase == .playing else { return }
                        self.phase = .idle
                    }
                }
                let turn = Turn(
                    id: UUID(),
                    date: Date(),
                    userText: text,
                    replyText: response.replyText,
                    usedMock: response.isMock,
                    usedJarvisAudio: kind == .jarvisPCM
                )
                turns.insert(turn, at: 0)
                saveTurns()
            } catch {
                phase = .error(error.localizedDescription)
            }
        }
    }

    /// Dismiss an error banner / stop any ongoing playback.
    func resetToIdle() {
        player.stop()
        phase = .idle
    }

    // MARK: - History

    func deleteTurns(at offsets: IndexSet) {
        turns.remove(atOffsets: offsets)
        saveTurns()
    }

    private func loadTurns() {
        guard let data = UserDefaults.standard.data(forKey: Self.turnsDefaultsKey),
              let decoded = try? JSONDecoder().decode([Turn].self, from: data)
        else { return }
        turns = decoded
    }

    private func saveTurns() {
        if let data = try? JSONEncoder().encode(turns) {
            UserDefaults.standard.set(data, forKey: Self.turnsDefaultsKey)
        }
    }
}
