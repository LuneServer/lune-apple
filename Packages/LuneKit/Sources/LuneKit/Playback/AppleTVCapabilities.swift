import AVFoundation
import CoreMedia
import Foundation
import VideoToolbox

#if canImport(UIKit)
import UIKit
#endif

/// Selectable playback engine for Apple TV.
public enum PlayerEnginePreference: String, CaseIterable, Sendable, Identifiable {
    /// AetherEngine (FFmpeg demux + VideoToolbox/dav1d + libass/PGS) for MKV Direct Play & anime.
    case aether
    /// Native Apple `AVPlayerViewController` + server Direct Stream/HLS.
    case native

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .aether: return "AetherEngine (recommended)"
        case .native: return "Apple native player"
        }
    }

    public static let userDefaultsKey = "lune_tv_player_engine"

    public static var current: PlayerEnginePreference {
        get {
            if let raw = UserDefaults.standard.string(forKey: userDefaultsKey),
               let pref = PlayerEnginePreference(rawValue: raw) {
                return pref
            }
            return .aether
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: userDefaultsKey)
        }
    }
}

/// How `AetherEngine` bridges audio codecs that cannot be stream-copied into fMP4 (DTS, TrueHD,
/// Opus, Vorbis, PCM, etc.). Defaults to `.lossless` (FLAC -> up to 7.1 LPCM) to avoid lossy
/// E-AC-3 re-encoding; `.surroundCompat` keeps surround working over legacy ARC links.
public enum AudioBridgePreference: String, CaseIterable, Sendable, Identifiable {
    case lossless
    case surroundCompat

    public var id: String { rawValue }

    public static let userDefaultsKey = "lune_audio_bridge_mode"

    public static var current: AudioBridgePreference {
        get {
            if let raw = UserDefaults.standard.string(forKey: userDefaultsKey),
               let pref = AudioBridgePreference(rawValue: raw) {
                return pref
            }
            return .lossless
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: userDefaultsKey)
        }
    }

    public static var isLosslessEnabled: Bool {
        get { current == .lossless }
        set { current = newValue ? .lossless : .surroundCompat }
    }
}

public enum AppleTVCapabilities {
    /// Configures and activates `AVAudioSession` for multichannel / Dolby Atmos (Dolby MAT 2.0)
    /// movie playback before probing output channels or starting `AVPlayer`.
    ///
    /// `setActive(true)` is a synchronous IPC to the system audio server that can block for
    /// hundreds of milliseconds while an HDMI/eARC receiver or AirPlay route renegotiates, so the
    /// whole configuration runs on a detached background task, never the main thread.
    /// Returns the active route's maximum output channel count (read after activation, when it is
    /// accurate), or `0` when unavailable.
    @discardableResult
    public nonisolated static func configureAudioSessionForPlayback() async -> Int {
        #if os(tvOS) || os(iOS)
        return await Task.detached(priority: .userInitiated) { () -> Int in
            let audioSession = AVAudioSession.sharedInstance()
            do {
                #if os(iOS)
                try audioSession.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
                #else
                try audioSession.setCategory(.playback, mode: .moviePlayback)
                #endif
                try audioSession.setActive(true)
                let maxChannels = audioSession.maximumOutputNumberOfChannels
                if maxChannels > 0 {
                    try? audioSession.setPreferredOutputNumberOfChannels(maxChannels)
                }
            } catch {
                // Keep playback functional even if the audio session cannot be reconfigured.
            }
            return audioSession.maximumOutputNumberOfChannels
        }.value
        #else
        return 0
        #endif
    }

    /// Shared display, HDR, and device-name probe used by both playback engines without touching `AVAudioSession`.
    @MainActor
    private static func probeDeviceDisplay(clientName: String?) -> (
        supportsHDR: Bool,
        supportsDoVi: Bool,
        maxWidth: Int,
        maxHeight: Int,
        clientName: String
    ) {
        let supportsHDR: Bool
        let supportsDoVi: Bool
        #if os(tvOS) || os(iOS)
        let hdrEligible = AVPlayer.eligibleForHDRPlayback
        supportsHDR = hdrEligible
        supportsDoVi = hdrEligible
        #else
        supportsHDR = true
        supportsDoVi = false
        #endif

        let maxWidth: Int
        let maxHeight: Int
        #if os(tvOS)
        // `UIScreen.main` is deprecated in tvOS 26; Apple TV has one screen, reached through the
        // app's window scene. The native bounds follow the current output mode (1080p on a 1080p TV).
        let screen = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
        let bounds = screen?.nativeBounds ?? .zero
        if max(bounds.width, bounds.height) >= 3840 {
            maxWidth = 3840
            maxHeight = 2160
        } else {
            maxWidth = 1920
            maxHeight = 1080
        }
        #else
        maxWidth = 3840
        maxHeight = 2160
        #endif

        let resolvedClientName: String
        if let clientName, !clientName.isEmpty {
            resolvedClientName = clientName
        } else {
            #if canImport(UIKit)
            let name = UIDevice.current.name
            resolvedClientName = name.isEmpty ? "Lune Apple TV" : name
            #else
            resolvedClientName = "Lune Apple"
            #endif
        }

        return (supportsHDR, supportsDoVi, maxWidth, maxHeight, resolvedClientName)
    }

    /// Probes runtime hardware & display capabilities for Apple TV 4K / Apple platforms.
    @MainActor
    public static func probe(
        maxBitrate: Int64? = nil,
        audioStreamIndex: Int? = nil,
        burnSubtitleStreamIndex: Int? = nil,
        startPositionMS: Int64? = nil,
        forceTranscode: Bool? = nil,
        clientName: String? = nil
    ) async -> ClientCapabilities {
        let outputChannels = await configureAudioSessionForPlayback()
        let display = probeDeviceDisplay(clientName: clientName)

        var videoCodecs = ["h264", "hevc"]
        if VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) {
            videoCodecs.append("av1")
        }

        let maxAudioChannels: Int
        #if os(tvOS) || os(iOS)
        maxAudioChannels = max(2, min(8, outputChannels))
        #else
        _ = outputChannels
        maxAudioChannels = 6
        #endif

        return ClientCapabilities(
            containers: ["mp4", "m4v", "mov"],
            videoCodecs: videoCodecs,
            audioCodecs: ["aac", "ac3", "eac3", "flac", "mp3"],
            supports10BitH264: false,
            supports10BitHEVC: true,
            supportsHDR: display.supportsHDR,
            supportsDoVi: display.supportsDoVi,
            maxAudioChannels: maxAudioChannels,
            maxBitrate: maxBitrate,
            maxWidth: display.maxWidth,
            maxHeight: display.maxHeight,
            audioStreamIndex: audioStreamIndex,
            burnSubtitleStreamIndex: burnSubtitleStreamIndex,
            startPositionMS: startPositionMS,
            forceTranscode: forceTranscode,
            clientName: display.clientName
        )
    }

    /// Probes capabilities when using `AetherEngine` (FFmpeg demux + VideoToolbox/dav1d + libass/PGS):
    /// enables Direct Play for MKV/WebM/TS/MP4, 10-bit H.264 (Hi10P anime), FLAC/Opus/DTS/TrueHD,
    /// and client-side audio/subtitle track switching without server remuxing or burn-in.
    ///
    /// Deliberately does **not** touch `AVAudioSession`: `AetherEngine` configures `.playback` /
    /// `.moviePlayback` itself, activates the session after its display-mode play gate so HDMI/Atmos
    /// negotiation doesn't race with HDR/frame-rate switching, and matches output channels per track
    /// instead of forcing `preferredOutputNumberOfChannels = maximumOutputNumberOfChannels` on stereo
    /// or 5.1 content.
    @MainActor
    public static func probeForAether(
        maxBitrate: Int64? = nil,
        startPositionMS: Int64? = nil,
        forceTranscode: Bool? = nil,
        clientName: String? = nil
    ) async -> ClientCapabilities {
        let display = probeDeviceDisplay(clientName: clientName)

        return ClientCapabilities(
            containers: ["mkv", "mp4", "m4v", "mov", "webm", "ts", "m2ts", "avi", "wmv"],
            videoCodecs: ["h264", "hevc", "av1", "vp9", "vp8", "mpeg2video", "vc1"],
            audioCodecs: ["aac", "ac3", "eac3", "flac", "alac", "mp3", "opus", "vorbis", "dts", "truehd", "pcm_s16le", "pcm_s24le"],
            supports10BitH264: true,
            supports10BitHEVC: true,
            supportsHDR: display.supportsHDR,
            supportsDoVi: display.supportsDoVi,
            maxAudioChannels: 8,
            maxBitrate: maxBitrate,
            maxWidth: display.maxWidth,
            maxHeight: display.maxHeight,
            audioStreamIndex: nil,
            supportsClientAudioSelection: true,
            burnSubtitleStreamIndex: nil,
            startPositionMS: startPositionMS,
            forceTranscode: forceTranscode,
            clientName: display.clientName
        )
    }
}
