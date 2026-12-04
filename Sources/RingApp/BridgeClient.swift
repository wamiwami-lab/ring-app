import Foundation

/// One completed exchange with the bridge (real or mock).
struct BridgeResponse {
    let replyText: String
    /// Raw PCM audio of the reply (24 kHz / 16-bit / mono), base64-encoded,
    /// when the bridge synthesized it with the JARVIS TTS route.
    let audioBase64: String?
    /// True when this is the built-in mock (bridge unreachable / not built).
    let isMock: Bool
}

/// Client for the K70 bridge.
///
/// Real bridge API (to be built on K70 after the phase-0 musegadget
/// pairing; the bridge is a thin HTTP front for the musegadget resident
/// service and also synthesizes the reply audio, so no API key lives in
/// the app):
///
///   POST {baseURL}/turn
///   request:  { "text": "<transcribed utterance>" }
///   response: { "replyText": "<Muse's reply text>",
///               "audioBase64": "<optional; raw PCM 24 kHz/16-bit/mono, base64>" }
///
/// Until the bridge exists — and whenever it is unreachable — every call
/// falls back to a mock response so the rest of the pipeline can be
/// exercised end to end.
final class BridgeClient {
    /// UserDefaults key for the user-editable bridge base URL.
    static let urlDefaultsKey = "bridgeURL"

    var configuredURL: URL? {
        let raw = UserDefaults.standard.string(forKey: Self.urlDefaultsKey)
            ?? Config.defaultBridgeURLString
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return nil }
        return url
    }

    private struct WireResponse: Decodable {
        let replyText: String
        let audioBase64: String?
    }

    /// Send one utterance text and return the reply. Never throws: any
    /// failure (unconfigured, network, HTTP, decode) becomes a mock.
    func sendTurn(text: String) async -> BridgeResponse {
        guard let base = configuredURL else { return Self.mock(for: text) }
        do {
            var request = URLRequest(url: base.appendingPathComponent("turn"))
            request.httpMethod = "POST"
            // The bridge turn includes Muse thinking time plus TTS
            // synthesis on K70; allow generous but bounded time.
            request.timeoutInterval = 360
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return Self.mock(for: text)
            }
            let decoded = try JSONDecoder().decode(WireResponse.self, from: data)
            return BridgeResponse(
                replyText: decoded.replyText,
                audioBase64: decoded.audioBase64,
                isMock: false
            )
        } catch {
            return Self.mock(for: text)
        }
    }

    static func mock(for text: String) -> BridgeResponse {
        let excerpt = String(text.prefix(40))
        return BridgeResponse(
            replyText: "ブリッジ未接続のためモック応答です。『\(excerpt)』と聞きました。",
            audioBase64: nil,
            isMock: true
        )
    }
}
