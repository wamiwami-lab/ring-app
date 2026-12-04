import Foundation

/// Static defaults for RingApp.
///
/// The bridge (a thin HTTP service on the home server K70, in front of the
/// musegadget resident service) is NOT built yet. Until it exists, every
/// bridge call fails over to the mock response in BridgeClient so the full
/// pipeline (record -> transcribe -> send -> speak) can still be exercised.
enum Config {
    /// Placeholder bridge base URL. Port 55227 is reserved for the ring
    /// bridge (55225 = music relay, 55226 = camera relay). The user can
    /// override this in Settings (tailnet or LAN address).
    static let defaultBridgeURLString = "http://192.168.11.100:55227"
}
