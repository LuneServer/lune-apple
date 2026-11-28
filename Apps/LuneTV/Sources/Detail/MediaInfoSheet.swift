import SwiftUI
import LuneKit
import LuneUI

/// Frosted Liquid Glass sheet displaying technical media metadata (container, resolution,
/// HDR/Dolby Vision, bitrate, file size, release group, and video/audio/subtitle streams).
///
/// Reused both from `ItemDetailView` (as a modal sheet) and from `AVPlayerViewController`'s
/// `customInfoViewControllers` Media Info tab during active playback.
public struct MediaInfoSheet: View {
    public let item: MediaItemDetailDTO
    public let playbackPlan: PlaybackPlan?
    public let showsDismissButton: Bool

    @Environment(\.dismiss) private var dismiss

    public init(
        item: MediaItemDetailDTO,
        playbackPlan: PlaybackPlan? = nil,
        showsDismissButton: Bool = true
    ) {
        self.item = item
        self.playbackPlan = playbackPlan
        self.showsDismissButton = showsDismissButton
    }

    private var videoStreams: [StreamInfo] {
        item.streams.filter { $0.type == "video" }
    }

    private var audioStreams: [StreamInfo] {
        item.streams.filter { $0.type == "audio" }
    }

    private var subtitleStreams: [StreamInfo] {
        item.streams.filter { $0.type == "subtitle" }
    }

    private var resolutionText: String {
        let label = DetailFormatting.resolutionLabel(width: item.videoWidth, height: item.videoHeight)
        if let w = item.videoWidth, let h = item.videoHeight, w > 0, h > 0 {
            if let label {
                return "\(label) (\(w)×\(h))"
            }
            return "\(w)×\(h)"
        }
        return label ?? "—"
    }

    private var hasRightColumnContent: Bool {
        !audioStreams.isEmpty || !subtitleStreams.isEmpty || !item.subtitles.isEmpty
    }

    public var body: some View {
        ZStack {
            if showsDismissButton {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
            }

            ScrollView(.vertical, showsIndicators: true) {
                sheetContent
                    .padding(showsDismissButton ? 36 : 0)
                    .background {
                        if showsDismissButton {
                            Color.clear
                                .glassEffect(
                                    .regular,
                                    in: RoundedRectangle(cornerRadius: LuneRadius.hero, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: LuneRadius.hero, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                                )
                        }
                    }
                    .frame(maxWidth: showsDismissButton ? 1680 : .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, showsDismissButton ? 80 : 40)
                    .padding(.vertical, showsDismissButton ? 44 : 20)
            }
        }
        .presentationBackground(.clear)
    }

    private var sheetContent: some View {
        VStack(alignment: .leading, spacing: 22) {
            header

            if hasRightColumnContent {
                HStack(alignment: .top, spacing: 24) {
                    leftColumn
                        .frame(maxWidth: .infinity, alignment: .topLeading)

                    rightColumn
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                leftColumn
            }
        }
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let playbackPlan {
                playbackSection(playbackPlan)
            }

            fileOverviewSection

            if !videoStreams.isEmpty {
                streamsSection(title: "Video Streams", streams: videoStreams)
            }
        }
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !audioStreams.isEmpty {
                streamsSection(title: "Audio Streams", streams: audioStreams)
            }

            if !subtitleStreams.isEmpty || !item.subtitles.isEmpty {
                subtitlesSection
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("MEDIA INFO")
                    .font(LuneFont.pill)
                    .tracking(1.4)
                    .foregroundStyle(LuneColor.inkSecondary)

                Text(item.title)
                    .font(LuneFont.sectionTitle)
                    .tracking(LuneFont.Tracking.sectionTitle)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if showsDismissButton {
                LuneSecondaryGlassButton("Done") {
                    dismiss()
                }
            }
        }
    }

    private func playbackSection(_ plan: PlaybackPlan) -> some View {
        LuneGlassCard(cornerRadius: LuneRadius.lg, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("Playback Session")
                        .font(LuneFont.cardTitle)
                        .foregroundStyle(LuneColor.ink)

                    Spacer()

                    let tone: Color = plan.mode == "direct"
                        ? LuneColor.healthy
                        : (plan.mode == "remux" ? LuneColor.telemetry : LuneColor.warning)
                    LuneGlassPill(plan.modeLabel, foregroundColor: tone)
                }

                Divider().overlay(LuneColor.hairline)

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), alignment: .leading),
                        GridItem(.flexible(), alignment: .leading),
                        GridItem(.flexible(), alignment: .leading),
                    ],
                    spacing: 16
                ) {
                    // Same wording as the player's Media Info tab and lune-web's stats overlay:
                    // Direct Play sends the file untouched; otherwise each stream either keeps its
                    // original bitstream (remuxed into a new container) or is re-encoded.
                    let isDirect = plan.mode == "direct"
                    metricCell(
                        label: "Video",
                        value: isDirect ? "Original" : (plan.videoCopy ? "Original (remuxed)" : "Transcoded")
                    )
                    metricCell(
                        label: "Audio",
                        value: isDirect || plan.audioCopy ? "Original" : "Transcoded"
                    )
                    metricCell(label: "Hardware Accel", value: plan.hwAccel?.uppercased() ?? "Software")
                }

                if !plan.reason.isEmpty {
                    Text(plan.reason)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            }
        }
        .focusable()
    }

    private var fileOverviewSection: some View {
        LuneGlassCard(cornerRadius: LuneRadius.lg, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text("File & Technical Specs")
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)

                Divider().overlay(LuneColor.hairline)

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), alignment: .leading),
                        GridItem(.flexible(), alignment: .leading),
                        GridItem(.flexible(), alignment: .leading),
                    ],
                    spacing: 16
                ) {
                    metricCell(label: "Container", value: item.container?.uppercased() ?? "—")
                    metricCell(label: "Resolution", value: resolutionText)
                    metricCell(label: "Dynamic Range", value: DetailFormatting.hdrLabel(item.videoHDR) ?? "SDR")
                    metricCell(label: "Bitrate", value: DetailFormatting.bitrateLabel(item.bitrate) ?? "—")
                    metricCell(label: "File Size", value: DetailFormatting.fileSizeLabel(item.fileSize) ?? "—")
                    metricCell(label: "Duration", value: DetailFormatting.durationLabel(ms: item.durationMS) ?? "—")

                    if let releaseGroup = item.releaseGroup, !releaseGroup.isEmpty {
                        metricCell(label: "Release Group", value: releaseGroup)
                    }
                    if let tmdbID = item.tmdbID, !tmdbID.isEmpty {
                        metricCell(label: "TMDB ID", value: tmdbID)
                    }
                    if let imdbID = item.imdbID, !imdbID.isEmpty {
                        metricCell(label: "IMDb ID", value: imdbID)
                    }
                }
            }
        }
        .focusable()
    }

    private func streamsSection(title: String, streams: [StreamInfo]) -> some View {
        LuneGlassCard(cornerRadius: LuneRadius.lg, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)

                Divider().overlay(LuneColor.hairline)

                ForEach(streams) { stream in
                    HStack(alignment: .center, spacing: 14) {
                        Text("#\(stream.index)")
                            .font(LuneFont.pill)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .luneTabular()
                            .frame(width: 44, alignment: .leading)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(streamPrimaryLabel(stream))
                                .font(LuneFont.cardSubtitle)
                                .foregroundStyle(LuneColor.ink)
                                .luneTabular()
                                .lineLimit(1)

                            if let secondary = streamSecondaryLabel(stream) {
                                Text(secondary)
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(LuneColor.inkSecondary)
                                    .luneTabular()
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 0)

                        HStack(spacing: 8) {
                            if stream.isDefault == true {
                                LuneGlassPill("Default")
                            }
                            if stream.forced == true {
                                LuneTelemetryPill("Forced")
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .focusable()
    }

    private var subtitlesSection: some View {
        LuneGlassCard(cornerRadius: LuneRadius.lg, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Subtitles")
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)

                Divider().overlay(LuneColor.hairline)

                if !item.subtitles.isEmpty {
                    ForEach(item.subtitles) { sub in
                        HStack(spacing: 12) {
                            Text(DetailFormatting.languageDisplayName(sub.language))
                                .font(LuneFont.cardSubtitle)
                                .foregroundStyle(LuneColor.ink)

                            Text(sub.label)
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(LuneColor.inkSecondary)
                                .lineLimit(1)

                            Spacer(minLength: 0)

                            HStack(spacing: 8) {
                                if let format = sub.format, !format.isEmpty {
                                    LuneGlassPill(format.uppercased())
                                }
                                if let source = sub.source, !source.isEmpty {
                                    LuneGlassPill(source.capitalized, foregroundColor: LuneColor.inkSecondary)
                                }
                                if sub.forced == true {
                                    LuneTelemetryPill("Forced")
                                }
                                if sub.requiresBurnIn == true {
                                    LuneGlassPill("Burn-in", foregroundColor: LuneColor.warning)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } else {
                    ForEach(subtitleStreams) { stream in
                        HStack(spacing: 14) {
                            Text("#\(stream.index)")
                                .font(LuneFont.pill)
                                .foregroundStyle(LuneColor.inkSecondary)
                                .luneTabular()
                                .frame(width: 44, alignment: .leading)
                            Text(streamPrimaryLabel(stream))
                                .font(LuneFont.cardSubtitle)
                                .foregroundStyle(LuneColor.ink)
                                .luneTabular()
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .focusable()
    }

    private func metricCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 14, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(LuneColor.inkMuted)
            Text(value)
                .font(LuneFont.cardSubtitle)
                .foregroundStyle(LuneColor.ink)
                .luneTabular()
        }
    }

    private func streamPrimaryLabel(_ stream: StreamInfo) -> String {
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

    private func streamSecondaryLabel(_ stream: StreamInfo) -> String? {
        var parts: [String] = []
        if let title = stream.title, !title.isEmpty { parts.append(title) }
        if let profile = stream.profile, !profile.isEmpty { parts.append(profile) }
        if let pixFmt = stream.pixFmt, !pixFmt.isEmpty { parts.append(pixFmt) }
        if let layout = stream.channelLayout, !layout.isEmpty { parts.append(layout) }
        if let transfer = stream.colorTransfer, !transfer.isEmpty { parts.append(transfer) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
