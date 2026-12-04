import Foundation
import Speech

enum TranscriberError: LocalizedError {
    case unavailable
    case notAuthorized

    var errorDescription: String? {
        switch self {
        case .unavailable: return "音声認識がこの端末で利用できません。"
        case .notAuthorized: return "音声認識の許可がありません。設定で許可してください。"
        }
    }
}

/// Japanese speech-to-text via the Speech framework (ja-JP).
///
/// Design decision (2026-12-04): start with the on-device / Apple-server
/// recognizer — no API key in the app and no extra latency. If accuracy is
/// not enough, transcription can later move behind the K70 bridge (OpenAI
/// transcription, same as the Echo) without changing the call sites: this
/// class is the only place that knows how transcription happens.
final class SpeechTranscriber {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))

    static func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    static var authorizationStatus: SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    /// Transcribe a recorded audio file (the microphone input writes
    /// 16 kHz mono WAV) and return the final transcript.
    func transcribe(fileURL: URL) async throws -> String {
        guard Self.authorizationStatus == .authorized else {
            throw TranscriberError.notAuthorized
        }
        guard let recognizer, recognizer.isAvailable else {
            throw TranscriberError.unavailable
        }
        let request = SFSpeechURLRecognitionRequest(url: fileURL)
        request.shouldReportPartialResults = false
        // requiresOnDeviceRecognition stays false: server-assisted
        // recognition gives better Japanese accuracy when online.

        return try await withCheckedThrowingContinuation { continuation in
            // The recognition handler can fire more than once; resume once.
            let lock = NSLock()
            var resumed = false
            func resumeOnce(_ result: Result<String, Error>) {
                lock.lock()
                defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true
                continuation.resume(with: result)
            }
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    resumeOnce(.failure(error))
                    return
                }
                guard let result, result.isFinal else { return }
                resumeOnce(.success(result.bestTranscription.formattedString))
            }
        }
    }
}
