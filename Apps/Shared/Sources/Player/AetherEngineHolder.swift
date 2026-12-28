import AetherEngine
import Foundation
import LuneKit

extension AudioBridgePreference {
    var aetherMode: AudioBridgeMode {
        switch self {
        case .lossless: .lossless
        case .surroundCompat: .surroundCompat
        }
    }
}

/// Routes non-Atmos AC-3 / E-AC-3 (<= 6 ch) through AetherEngine's FFmpeg -> lossless FLAC/LPCM
/// bridge when Lossless Audio is enabled, avoiding Apple's native Dolby `dialnorm` attenuation
/// while keeping the exact channel layout (2.0 stays 2.0, 5.1 stays 5.1) and leaving Dolby Atmos
/// tracks untouched on stream-copy for native Dolby MAT passthrough.
enum AetherDolbyLPCMBridge {
    static func shaping(
        forPlan plan: PlaybackPlan,
        selectedAudioIndex: Int?,
        bridgePreference: AudioBridgePreference
    ) -> AudioShaping {
        guard plan.mode == "direct", bridgePreference == .lossless else {
            return AudioShaping()
        }
        let track: AudioTrackDTO?
        if let idx = selectedAudioIndex {
            track = plan.audioTracks.first(where: { $0.index == idx })
        } else {
            track = plan.audioTracks.first(where: { $0.isDefault == true }) ?? plan.audioTracks.first
        }
        guard let track else { return AudioShaping() }
        let titleLower = (track.title ?? "").lowercased()
        let isAtmos = track.isAtmos == true
            || titleLower.contains("atmos")
            || titleLower.contains("joc")
        return shaping(
            codec: track.codec,
            channels: track.channels ?? 0,
            isAtmos: isAtmos,
            bridgePreference: bridgePreference
        )
    }

    static func shaping(
        forTrack track: TrackInfo,
        bridgePreference: AudioBridgePreference
    ) -> AudioShaping {
        shaping(
            codec: track.codec,
            channels: track.channels,
            isAtmos: track.isAtmos,
            bridgePreference: bridgePreference
        )
    }

    @MainActor
    static func reconcile(
        engine: AetherEngine,
        plan: PlaybackPlan?,
        audioTracks: [TrackInfo],
        activeTrackIndex: Int?,
        bridgePreference: AudioBridgePreference = .current
    ) {
        guard plan?.mode == "direct",
              let activeTrackIndex,
              let track = audioTracks.first(where: { $0.id == activeTrackIndex }) else {
            return
        }
        let desired = shaping(forTrack: track, bridgePreference: bridgePreference)
        if engine.audioShaping != desired {
            engine.setAudioShaping(desired)
        }
    }

    private static func shaping(
        codec: String,
        channels: Int,
        isAtmos: Bool,
        bridgePreference: AudioBridgePreference
    ) -> AudioShaping {
        guard bridgePreference == .lossless, !isAtmos else { return AudioShaping() }
        let normalized = codec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized == "ac3" || normalized == "eac3" else { return AudioShaping() }
        // Only engage for <= 6 ch (mono/stereo/5.1) so 7.1+ tracks are never downmixed.
        guard channels > 0, channels <= 6 else { return AudioShaping() }
        return AudioShaping(maxChannels: 6)
    }
}

/// Holds a single app-lifetime `AetherEngine` instance per AetherEngine's host contract
/// so display-criteria switches and audio session ownership stay seamless across episodes.
@MainActor
final class AetherEngineHolder {
    /// The player screen whose title the engine is playing.
    weak var owner: PlayerLoads?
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
