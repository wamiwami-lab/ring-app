import Foundation
import Speech
import UIKit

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
    @Published private(set) var ringState: RingConnectionState = .searching

    private let input: AudioInputSource = MicrophoneInput()
    private let ring = RingBLE()
    /// True while the current recording comes from the ring, so the PTT
    /// button cannot end it early.
    private var recordingFromRing = false
    private let transcriber = SpeechTranscriber()
    private let bridge = BridgeClient()
    private let player = ReplyPlayer()

    private static let turnsDefaultsKey = "turns.v1"

    /// Turn currently waiting on the bridge. Kept so polling can resume
    /// after the app has been backgrounded (the bridge holds the result
    /// server-side for 15 minutes).
    private var pendingTurnId: String?
    private var pendingUserText: String?
    private var isPolling = false

    init() {
        loadTurns()
        ring.onStateChange = { [weak self] state in
            Task { @MainActor [weak self] in self?.ringState = state }
        }
        ring.onRecordingStarted = { [weak self] in
            Task { @MainActor [weak self] in self?.ringRecordingStarted() }
        }
        ring.onRecordingFinished = { [weak self] url in
            Task { @MainActor [weak self] in self?.ringRecordingFinished(url) }
        }
        ring.onRecordingCancelled = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.recordingFromRing else { return }
                self.recordingFromRing = false
                self.player.stopKeepAlive()
                self.phase = .idle
            }
        }
        ringState = ring.state
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.resumePendingTurnIfNeeded()
            }
        }
    }

    // MARK: - Permissions

    func requestPermissions() async {
        micGranted = await MicrophoneInput.requestPermission()
        speechGranted = await SpeechTranscriber.requestAuthorization() == .authorized
    }

    var permissionsOK: Bool { micGranted && speechGranted }

    // MARK: - PTT

    func beginRecording() {
        guard phase == .idle, !recordingFromRing else { return }
        do {
            try input.startRecording()
            phase = .recording
        } catch {
            phase = .error(error.localizedDescription)
        }
    }

    func finishRecordingAndSend() {
        guard phase == .recording, !recordingFromRing else { return }
        guard let fileURL = input.stopRecording() else {
            phase = .idle
            return
        }
        transcribeAndSend(fileURL: fileURL)
    }

    // MARK: - Ring (BLE) input

    private func ringRecordingStarted() {
        guard phase == .idle || isErrorPhase else { return }
        recordingFromRing = true
        phase = .recording
        // Keep the app alive from the very start of the utterance so the
        // whole turn completes even with the phone asleep: BLE wake ->
        // recording -> transcription -> bridge polling -> reply playback.
        player.startKeepAlive()
    }

    private func ringRecordingFinished(_ fileURL: URL) {
        guard recordingFromRing else { return }
        recordingFromRing = false
        transcribeAndSend(fileURL: fileURL)
    }

    private var isErrorPhase: Bool {
        if case .error = phase { return true }
        return false
    }

    /// Shared pipeline for both inputs: transcribe -> bridge -> play.
    private func transcribeAndSend(fileURL: URL) {
        phase = .transcribing
        Task {
            do {
                let text = try await transcriber.transcribe(fileURL: fileURL)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    player.stopKeepAlive()
                    phase = .error("聞き取れませんでした。もう一度お試しください。")
                    return
                }
                lastTranscript = text
                phase = .waitingBridge
                guard let turnId = await bridge.startTurn(text: text) else {
                    finishTurn(userText: text, response: BridgeClient.mock(for: text))
                    return
                }
                pendingTurnId = turnId
                pendingUserText = text
                // Keep the app alive in the background so polling
                // continues and the reply can play even if the user
                // switches apps while waiting.
                player.startKeepAlive()
                await awaitPendingResult()
            } catch {
                player.stopKeepAlive()
                phase = .error(error.localizedDescription)
            }
        }
    }

    /// Poll the bridge for the pending turn's result and finish the turn.
    /// Safe to re-enter after a foreground return: if the earlier polling
    /// task died while suspended, this starts a fresh one for the same
    /// turnId.
    private func awaitPendingResult() async {
        guard let turnId = pendingTurnId, let userText = pendingUserText,
              !isPolling else { return }
        isPolling = true
        let response = await bridge.pollResult(
            turnId: turnId,
            deadline: Date().addingTimeInterval(360)
        )
        isPolling = false
        guard pendingTurnId == turnId else { return } // superseded / reset
        pendingTurnId = nil
        pendingUserText = nil
        if let response {
            finishTurn(userText: userText, response: response)
        } else if Task.isCancelled {
            // Suspended or cancelled mid-wait: stay in .waitingBridge; the
            // foreground observer re-enters polling.
            pendingTurnId = turnId
            pendingUserText = userText
        } else {
            finishTurn(userText: userText, response: BridgeClient.mock(for: userText))
        }
    }

    private func resumePendingTurnIfNeeded() {
        guard phase == .waitingBridge, pendingTurnId != nil, !isPolling else { return }
        Task { await awaitPendingResult() }
    }

    /// Play a finished response and record it in the history.
    private func finishTurn(userText: String, response: BridgeResponse) {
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
            userText: userText,
            replyText: response.replyText,
            usedMock: response.isMock,
            usedJarvisAudio: kind == .jarvisPCM
        )
        turns.insert(turn, at: 0)
        saveTurns()
    }

    /// Dismiss an error banner / stop any ongoing playback.
    func resetToIdle() {
        player.stop()
        pendingTurnId = nil
        pendingUserText = nil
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
