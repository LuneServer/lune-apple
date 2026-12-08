import AetherEngine
import Foundation

/// Holds a single app-lifetime `AetherEngine` instance per AetherEngine's host contract
/// so display-criteria switches and audio session ownership stay seamless across episodes.
@MainActor
final class AetherEngineHolder {
    static let shared = AetherEngineHolder()

    private var cachedEngine: AetherEngine?

    func engine() throws -> AetherEngine {
        if let cachedEngine {
            return cachedEngine
        }
        let created = try AetherEngine()
        created.nativeAudioSessionActivationEnabled = true
        created.deactivatesAudioSessionOnStop = true
        #if os(iOS)
        // The iOS player draws its own transport (no AVPlayerViewController), so the engine owns
        // the system Now Playing session on every route: Control Center, the Lock Screen and
        // headphone / AirPods commands. Must be set before the first `load()`.
        created.ownsVideoNowPlayingSession = true
        created.ownsVideoNowPlayingCommands = true
        created.ownsSoftwareNowPlaying = true
        created.backgroundPlaybackEnabled = true
        #endif
        cachedEngine = created
        return created
    }
}
