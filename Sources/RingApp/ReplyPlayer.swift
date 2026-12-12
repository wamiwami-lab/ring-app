import AVFoundation
import Foundation

/// Which voice route actually spoke a reply.
enum PlaybackKind {
    /// PCM audio synthesized on K70 (JARVIS voice route).
    case jarvisPCM
    /// On-device AVSpeechSynthesizer fallback.
    case iosTTS
}

/// Plays Muse's reply back to the user's earphones.
///
/// Preferred route: the bridge returns PCM audio synthesized on K70 with
/// the JARVIS voice (OpenAI TTS via the tts-effect proxy). Fallback: when
/// there is no usable audio (mock mode, bridge without TTS, decode
/// failure), speak the reply text with the iOS standard voice instead.
///
/// Playback uses a FRESH AVAudioEngine for every reply. Reusing one
/// engine across record/play cycles left it in states where the second
/// reply silently never played; a fresh engine per play removes that
/// whole class of failure. The background keep-alive runs on its own
/// separate engine so the two never interfere.
final class ReplyPlayer: NSObject {
    private var playbackEngine: AVAudioEngine?
    private var playbackNode: AVAudioPlayerNode?
    private let keepAliveEngine = AVAudioEngine()
    private let keepAliveNode = AVAudioPlayerNode()
    private var keepAliveAttached = false
    private var keepAliveRunning = false
    private let synthesizer = AVSpeechSynthesizer()
    private var onFinished: (() -> Void)?
    /// Incremented per play() so stale callbacks (e.g. didCancel from
    /// stopping the previous utterance) cannot finish the new playback.
    private var generation = 0
    private var currentUtterance: AVSpeechUtterance?
    private var watchdog: DispatchWorkItem?

    /// True while the caller wants background keep-alive; used to resume
    /// after an audio-session interruption (phone call, alarm, another
    /// app taking audio focus).
    private var wantsKeepAlive = false

    override init() {
        super.init()
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw)
        else { return }
        switch type {
        case .began:
            // System took the audio session; engines are paused by iOS.
            keepAliveRunning = false
        case .ended:
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            if options.contains(.shouldResume) {
                if wantsKeepAlive { startKeepAlive() }
                playbackNode?.play()
            }
        @unknown default:
            break
        }
    }

    /// Play a reply. Returns the route used; `onFinished` fires once when
    /// playback ends (or is cancelled), on an arbitrary queue.
    @discardableResult
    func play(_ response: BridgeResponse, onFinished: @escaping () -> Void) -> PlaybackKind {
        stop()
        generation += 1
        let gen = generation
        self.onFinished = onFinished
        activatePlaybackSession()
        if let audioBase64 = response.audioBase64,
           let data = Data(base64Encoded: audioBase64),
           playPCM(data, generation: gen) {
            // Watchdog: never let a missing completion callback wedge
            // the pipeline in .playing (observed with mock replies).
            let seconds = Double(data.count) / 48_000.0 + 5
            armWatchdog(generation: gen, after: seconds)
            return .jarvisPCM
        }
        let utterance = AVSpeechUtterance(string: response.replyText)
        utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        currentUtterance = utterance
        synthesizer.speak(utterance)
        let seconds = min(60, Double(response.replyText.count) * 0.3 + 5)
        armWatchdog(generation: gen, after: seconds)
        return .iosTTS
    }

    private func armWatchdog(generation gen: Int, after seconds: Double) {
        watchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.generation == gen else { return }
            self.finish()
        }
        watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    func stop() {
        watchdog?.cancel()
        watchdog = nil
        currentUtterance = nil
        onFinished = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        stopKeepAlive()
        teardownPlaybackEngine()
    }

    /// Play back under the .playback category: with .playAndRecord (used
    /// for recording) iOS caps the output volume well below the normal
    /// media level, which made replies sound far too quiet. The mic input
    /// re-selects .playAndRecord when the next recording starts.
    private func activatePlaybackSession() {
        let session = AVAudioSession.sharedInstance()
        // duckOthers: music from another app is lowered while the reply
        // plays and comes back afterwards, instead of being stopped.
        try? session.setCategory(.playback, mode: .spokenAudio,
                                 options: [.duckOthers])
        try? session.setActive(true, options: [])
    }

    // MARK: - PCM playback (24 kHz / 16-bit / mono, as produced by the bridge)

    private func playPCM(_ data: Data, generation gen: Int) -> Bool {
        let byteCount = data.count - (data.count % 2)
        guard byteCount >= 2,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                         sampleRate: 24_000,
                                         channels: 1,
                                         interleaved: true),
              let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(byteCount / 2))
        else { return false }

        buffer.frameLength = AVAudioFrameCount(byteCount / 2)
        data.withUnsafeBytes { raw in
            if let src = raw.baseAddress, let dst = buffer.int16ChannelData?[0] {
                memcpy(dst, src, byteCount)
            }
        }

        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
        } catch {
            return false
        }
        playbackEngine = engine
        playbackNode = node
        node.scheduleBuffer(buffer) { [weak self] in
            guard let self, self.generation == gen else { return }
            self.finish()
        }
        node.play()
        return true
    }

    private func teardownPlaybackEngine() {
        let engine = playbackEngine
        let node = playbackNode
        playbackNode = nil
        playbackEngine = nil
        node?.stop()
        if let engine {
            // Stop the engine off the current thread and slightly later:
            // finish() can be called from the player node's buffer
            // completion handler, and stopping the engine synchronously
            // inside that callback crashed the app right as a reply ended.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.15) {
                engine.stop()
            }
        }
    }

    private func finish() {
        // Buffer completion handlers and synthesizer delegate callbacks
        // arrive on background queues; do all state changes on the main
        // queue so engine teardown never runs inside a render callback.
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.finish() }
            return
        }
        watchdog?.cancel()
        watchdog = nil
        currentUtterance = nil
        let callback = onFinished
        onFinished = nil
        teardownPlaybackEngine()
        callback?()
    }

    // MARK: - Background keep-alive

    /// While a bridge turn is pending, loop a silent buffer so iOS keeps
    /// the app (and its polling) alive in the background and the reply can
    /// start playing the moment it arrives, even if the user has switched
    /// to another app. Requires the `audio` background mode (project.yml)
    /// and an active playback audio session.
    func startKeepAlive() {
        wantsKeepAlive = true
        guard !keepAliveRunning,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                         sampleRate: 24_000,
                                         channels: 1,
                                         interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: 24_000)
        else { return }
        buffer.frameLength = 24_000 // 1 second of zeros (silence)

        activatePlaybackSession()

        if !keepAliveAttached {
            keepAliveEngine.attach(keepAliveNode)
            keepAliveEngine.connect(keepAliveNode, to: keepAliveEngine.mainMixerNode, format: format)
            keepAliveAttached = true
        }
        do {
            try keepAliveEngine.start()
        } catch {
            return
        }
        keepAliveNode.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        keepAliveNode.play()
        keepAliveRunning = true
    }

    func stopKeepAlive() {
        wantsKeepAlive = false
        guard keepAliveRunning else { return }
        keepAliveNode.stop()
        keepAliveEngine.stop()
        keepAliveRunning = false
    }
}

extension ReplyPlayer: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didFinish utterance: AVSpeechUtterance) {
        guard utterance === currentUtterance else { return }
        finish()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didCancel utterance: AVSpeechUtterance) {
        guard utterance === currentUtterance else { return }
        finish()
    }
}
