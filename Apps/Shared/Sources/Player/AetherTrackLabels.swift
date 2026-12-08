import AetherEngine
import Foundation
import LuneKit

/// Track menu wording shared by the tvOS and iOS Aether players: language first (codec-only
/// container names like `PGS` / `SRT` / `AC3` are dropped in favour of the language), then flags
/// (Forced, SDH, Commentary, AD), then format / channels.
enum AetherTrackLabels {
    /// Container track names that only repeat the codec ("PGS", "SRT", "AC3"…) and say nothing
    /// a viewer can choose by; these are replaced by the language name.
    static let codecOnlyTrackNames: Set<String> = [
        "pgs", "pgssub", "hdmv_pgs_subtitle", "sup", "srt", "subrip", "ass", "ssa",
        "vobsub", "dvd_subtitle", "dvdsub", "dvb_subtitle", "dvbsub", "webvtt", "vtt",
        "mov_text", "tx3g", "text", "subtitle", "subtitles",
        "aac", "ac3", "eac3", "e-ac-3", "dts", "dts-hd", "truehd", "flac", "opus", "mp3", "pcm",
    ]

    static func descriptiveTrackName(_ track: TrackInfo, languageName: String?) -> String? {
        let name = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = name.lowercased()
        guard !name.isEmpty,
              lower != track.codec.lowercased(),
              !codecOnlyTrackNames.contains(lower),
              lower != languageName?.lowercased()
        else { return nil }
        return name
    }

    static func subtitleFormatLabel(_ codec: String) -> String? {
        switch codec.lowercased() {
        case "hdmv_pgs_subtitle", "pgssub": return "PGS"
        case "subrip", "srt": return "SRT"
        case "ass", "ssa": return "ASS"
        case "dvd_subtitle": return "VobSub"
        case "dvb_subtitle": return "DVB"
        case "webvtt": return "WebVTT"
        case "mov_text": return "TX3G"
        case "": return nil
        default: return codec.uppercased()
        }
    }

    static func languageName(for track: TrackInfo) -> String? {
        guard let lang = track.language, !lang.isEmpty else { return nil }
        return DetailFormatting.languageDisplayName(lang)
    }

    /// "English · Director's Commentary · Commentary · Atmos" / "Japanese · 5.1".
    static func audioTitle(_ track: TrackInfo) -> String {
        let language = languageName(for: track)
        var parts: [String] = []
        if let language { parts.append(language) }
        if let name = descriptiveTrackName(track, languageName: language) {
            parts.append(name)
        }
        if track.isCommentary { parts.append("Commentary") }
        if track.isVisualImpaired { parts.append("AD") }
        if track.isAtmos {
            parts.append("Atmos")
        } else if track.channels > 0, let ch = DetailFormatting.audioChannelsLabel(track.channels) {
            parts.append(ch)
        }
        return parts.isEmpty ? "Track \(track.id)" : parts.joined(separator: " · ")
    }

    /// "English · Signs & Songs · Forced · ASS". Prefers Lune's own label for the stream when it
    /// is descriptive and the container's name is not.
    static func subtitleTitle(_ track: TrackInfo, plan: PlaybackPlan?) -> String {
        let language = languageName(for: track)
        let serverLabel = plan?.subtitles
            .first(where: { $0.streamIndex == track.id })?
            .label.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = descriptiveTrackName(track, languageName: language)
            ?? serverLabel.flatMap { label in
                let lower = label.lowercased()
                return label.isEmpty || codecOnlyTrackNames.contains(lower)
                    || lower == language?.lowercased() ? nil : label
            }

        var parts: [String] = []
        parts.append(language ?? name ?? "Subtitle \(track.id)")
        if language != nil, let name { parts.append(name) }
        if track.isForced && !(name?.localizedCaseInsensitiveContains("forced") ?? false) {
            parts.append("Forced")
        }
        if track.isHearingImpaired && !(name?.localizedCaseInsensitiveContains("sdh") ?? false) {
            parts.append("SDH")
        }
        if track.isCommentary { parts.append("Commentary") }
        if let format = subtitleFormatLabel(track.codec) { parts.append(format) }
        return parts.joined(separator: " · ")
    }

    static func videoFormatLabel(_ format: VideoFormat) -> String {
        switch format {
        case .sdr: return "SDR"
        case .hdr10: return "HDR10"
        case .hdr10Plus: return "HDR10+"
        case .hlg: return "HLG"
        case .dolbyVision: return "Dolby Vision"
        }
    }
}

/// Which subtitle track an Aether load starts on.
enum AetherSubtitleStart: Equatable {
    /// The server's `selected_subtitle_index` (none means off).
    case serverDefault
    case off
    /// An entry of `PlaybackPlan.subtitles`, by its `index`.
    case catalog(Int)
    /// An AetherEngine `TrackInfo.id`, to keep the current track across a reload.
    case engineTrack(Int)

    /// From `PlaybackLaunchRequest.subtitleID`: "off", a catalog index, or nil for the server's pick.
    init(requestID: String?) {
        if requestID == PlaybackLaunchRequest.subtitlesOffID {
            self = .off
        } else if let index = requestID.flatMap(Int.init) {
            self = .catalog(index)
        } else {
            self = .serverDefault
        }
    }

    /// Maps the start choice to the engine track id to activate at load: an embedded track's
    /// stream index (AetherEngine draws bitmap tracks itself), or `externalSubtitleTrackIDBase` +
    /// position for a registered sidecar.
    @MainActor
    func initialTrackID(plan: PlaybackPlan, sidecarPositions: [Int: Int]) -> Int? {
        let catalogIndex: Int
        switch self {
        case .off: return nil
        case .engineTrack(let id): return id
        case .catalog(let index): catalogIndex = index
        case .serverDefault:
            guard let index = plan.selectedSubtitleIndex else { return nil }
            catalogIndex = index
        }
        guard let sub = plan.subtitles.first(where: { $0.index == catalogIndex }) else { return nil }
        if sub.source == "sidecar" {
            guard let position = sidecarPositions[sub.index] else { return nil }
            return AetherEngine.externalSubtitleTrackIDBase + position
        }
        return sub.streamIndex
    }
}
