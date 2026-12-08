import LuneKit

/// Labels for the Media Info sheet's stream rows and Playback Session, shared by tvOS and iOS.
enum MediaStreamLabels {
    /// "HEVC · 3840×2160 · Dolby Vision · DoVi P8", "EAC3 · English · 5.1", "SUBRIP · English".
    static func primary(_ stream: StreamInfo) -> String {
        var parts: [String] = [stream.codec.uppercased()]
        if stream.type == "video" {
            if let w = stream.width, let h = stream.height, w > 0, h > 0 {
                parts.append("\(w)×\(h)")
            }
            if let hdr = DetailFormatting.hdrLabel(stream.hdr) {
                parts.append(hdr)
            }
            if let dv = stream.dvProfile {
                parts.append("DoVi P\(dv)")
            }
        } else if stream.type == "audio" {
            if let lang = stream.language, !lang.isEmpty {
                parts.append(DetailFormatting.languageDisplayName(lang))
            }
            if let ch = DetailFormatting.audioChannelsLabel(stream.channels) {
                parts.append(ch)
            }
        } else {
            if let lang = stream.language, !lang.isEmpty {
                parts.append(DetailFormatting.languageDisplayName(lang))
            }
        }
        return parts.joined(separator: " · ")
    }

    /// Title, profile, pixel format, channel layout and transfer, when present.
    static func secondary(_ stream: StreamInfo) -> String? {
        var parts: [String] = []
        if let title = stream.title, !title.isEmpty { parts.append(title) }
        if let profile = stream.profile, !profile.isEmpty { parts.append(profile) }
        if let pixFmt = stream.pixFmt, !pixFmt.isEmpty { parts.append(pixFmt) }
        if let layout = stream.channelLayout, !layout.isEmpty { parts.append(layout) }
        if let transfer = stream.colorTransfer, !transfer.isEmpty { parts.append(transfer) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Same wording as the player's Media Info tab and lune-web's stats overlay: Direct Play
    /// sends the file untouched; otherwise each stream either keeps its original bitstream
    /// (remuxed into a new container) or is re-encoded.
    static func videoDelivery(_ plan: PlaybackPlan) -> String {
        if plan.mode == "direct" { return "Original" }
        return plan.videoCopy ? "Original (remuxed)" : "Transcoded"
    }

    static func audioDelivery(_ plan: PlaybackPlan) -> String {
        plan.mode == "direct" || plan.audioCopy ? "Original" : "Transcoded"
    }

    static func hardwareAcceleration(_ plan: PlaybackPlan) -> String {
        plan.hwAccel?.uppercased() ?? "Software"
    }
}
