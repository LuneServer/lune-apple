import Foundation

/// Detail-page formatters shared by the tvOS and iOS apps (resolution, HDR, channels, timecodes,
/// episode codes, bitrates, languages). Runtimes delegate to `LuneShellFormat.formatDuration`.
enum DetailFormatting {
    static func resolutionLabel(width: Int?, height: Int?) -> String? {
        let w = width ?? 0
        let h = height ?? 0
        guard w > 0 || h > 0 else { return nil }
        if w >= 3800 || h >= 2100 { return "4K" }
        if w >= 2500 || h >= 1400 { return "1440p" }
        if w >= 1900 || h >= 1000 { return "1080p" }
        if w >= 1200 || h >= 700 { return "720p" }
        if h >= 480 { return "480p" }
        return h > 0 ? "\(h)p" : nil
    }

    static func hdrLabel(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let lower = raw.lowercased()
        if lower == "sdr" || lower == "none" { return nil }
        if lower.contains("dovi") || lower.contains("dolby") { return "DV" }
        if lower.contains("hdr10+") { return "HDR10+" }
        if lower.contains("hdr10") { return "HDR10" }
        if lower.contains("hlg") { return "HLG" }
        if lower.contains("hdr") { return "HDR" }
        return raw.uppercased()
    }

    static func audioChannelsLabel(_ channels: Int?) -> String? {
        guard let channels, channels > 0 else { return nil }
        switch channels {
        case 1: return "1.0"
        case 2: return "2.0"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(channels)ch"
        }
    }

    /// Same wording as everywhere else (`LuneShellFormat.formatDuration`, lune-web's
    /// `formatRuntime`): `1h 12m` / `42m`, seconds under a minute, never `0m`.
    static func durationLabel(ms: Int64) -> String? {
        LuneShellFormat.formatDuration(ms: ms)
    }

    static func timecode(ms: Int64) -> String {
        let totalSeconds = max(0, Int(ms / 1000))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func episodeCode(season: Int?, episode: Int?, absolute: Int? = nil) -> String? {
        if let s = season, let e = episode {
            return String(format: "S%02dE%02d", s, e)
        }
        if let e = episode {
            return String(format: "E%02d", e)
        }
        if let abs = absolute {
            return String(format: "E%02d", abs)
        }
        return nil
    }

    static func shortEpisodeCode(episode: Int?, absolute: Int? = nil) -> String? {
        if let e = episode {
            return String(format: "E%02d", e)
        }
        if let abs = absolute {
            return String(format: "E%02d", abs)
        }
        return nil
    }

    static func bitrateLabel(_ bps: Int64) -> String? {
        guard bps > 0 else { return nil }
        let mbps = Double(bps) / 1_000_000.0
        if mbps >= 1.0 {
            return String(format: "%.1f Mbps", mbps)
        }
        let kbps = Double(bps) / 1_000.0
        return String(format: "%.0f kbps", kbps)
    }

    static func fileSizeLabel(_ bytes: Int64) -> String? {
        guard bytes > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func languageDisplayName(_ code: String?) -> String {
        guard let code, !code.isEmpty else { return "Unknown" }
        let lower = code.lowercased()
        if lower == "und" || lower == "unk" { return "Undetermined" }
        if let localized = Locale.current.localizedString(forLanguageCode: lower) {
            return localized.capitalized
        }
        return code.uppercased()
    }
}
