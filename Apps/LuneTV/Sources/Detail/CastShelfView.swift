import SwiftUI
import LuneKit
import LuneUI

/// Horizontal `.focusSection()` shelf of circular Cast & Crew portraits (`180×180pt`).
/// Clicking any person navigates to local Discover filtered by `.person`.
public struct CastShelfView: View {
    public let title: String
    public let people: [CreditPersonDTO]
    public let portraitSize: CGFloat

    public init(
        title: String = "Cast & Crew",
        people: [CreditPersonDTO],
        portraitSize: CGFloat = 180
    ) {
        self.title = title
        self.people = people
        self.portraitSize = portraitSize
    }

    public var body: some View {
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: 24) {
                Text(title)
                    .font(LuneFont.sectionTitle)
                    .tracking(LuneFont.Tracking.sectionTitle)
                    .foregroundStyle(LuneColor.ink)
                    .padding(.horizontal, 80)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 36) {
                        ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                            CastPortraitLink(person: person, size: portraitSize)
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 28)
                }
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }
}

private struct CastPortraitLink: View {
    let person: CreditPersonDTO
    let size: CGFloat

    @FocusState private var isFocused: Bool

    private var monogram: String {
        let parts = person.name
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .compactMap(\.first)
            .map { String($0).uppercased() }
        return parts.isEmpty ? "?" : parts.joined()
    }

    var body: some View {
        VStack(spacing: 24) {
            NavigationLink(value: AppDestination.discover(kind: .person, value: person.name)) {
                LuneArtworkImage(
                    path: person.photoURL,
                    contentMode: .fill,
                    alignment: .top,
                    fallbackMonogram: monogram,
                    fallbackMarkSize: size * 0.30
                )
                .frame(width: size, height: size)
                .clipped()
            }
            .buttonStyle(.card)
            .buttonBorderShape(.circle)
            .focused($isFocused)

            VStack(spacing: 3) {
                Text(person.name)
                    .font(LuneFont.cardTitle)
                    .tracking(LuneFont.Tracking.cardTitle)
                    .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.ink)
                    .lineLimit(1)

                if let role = person.role, !role.isEmpty {
                    Text(role)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .opacity(isFocused ? 1.0 : 0.65)
                        .lineLimit(1)
                }
            }
            .padding(.top, 4)
            .frame(width: max(196, size + 16))
            .multilineTextAlignment(.center)
            .animation(.easeOut(duration: 0.18), value: isFocused)
        }
    }
}

// MARK: - Shared Detail Formatters & Navigation Cards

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

/// 2:3 Poster `NavigationLink` card visually matching `LunePosterCard`,
/// avoiding nested `Button` inside `NavigationLink` on tvOS.
struct DetailPosterNavCard: View {
    let destination: AppDestination
    let title: String
    let subtitle: String?
    let artworkPath: String?
    let badges: [LunePosterBadgeItem]
    let isWatched: Bool
    let width: CGFloat
    let height: CGFloat

    @FocusState private var isFocused: Bool

    init(
        destination: AppDestination,
        title: String,
        subtitle: String? = nil,
        artworkPath: String?,
        badges: [LunePosterBadgeItem] = [],
        isWatched: Bool = false,
        width: CGFloat = 250,
        height: CGFloat = 375
    ) {
        self.destination = destination
        self.title = title
        self.subtitle = subtitle
        self.artworkPath = artworkPath
        self.badges = badges
        self.isWatched = isWatched
        self.width = width
        self.height = height
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            NavigationLink(value: destination) {
                ZStack(alignment: .topLeading) {
                    LuneArtworkImage(path: artworkPath, alignment: .top, fallbackMarkSize: 52)
                        .frame(width: width, height: height)

                    if !badges.isEmpty || isWatched {
                        HStack(alignment: .center, spacing: 6) {
                            LunePosterBadgeRow(badges: badges)
                            Spacer(minLength: 0)
                            if isWatched {
                                LunePosterWatchedBadge()
                            }
                        }
                        .frame(height: LunePosterBadge.height)
                        .padding(LunePosterBadge.inset)
                    }
                }
                .frame(width: width, height: height)
                .clipped()
            }
            .buttonStyle(.card)
            .buttonBorderShape(.roundedRectangle(radius: LuneRadius.md))
            .focused($isFocused)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(LuneFont.cardTitle)
                    .tracking(LuneFont.Tracking.cardTitle)
                    .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.ink)
                    .lineLimit(1)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .opacity(isFocused ? 1.0 : 0.65)
                        .luneTabular()
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// 16:9 Episode card visually matching `LuneBackdropCard`, supporting context menu
/// actions without nested buttons on tvOS. Navigates via `NavigationLink` by default,
/// or invokes `onSelect` as a `Button` when used for in-place episode switching.
struct DetailEpisodeNavCard: View {
    let episode: SeriesEpisodeDTO
    let fallbackBackdropPath: String?
    let isCurrentEpisode: Bool
    let onPlay: () -> Void
    let onStartOver: () -> Void
    let onToggleWatched: () -> Void
    var onSelect: (() -> Void)? = nil
    var onFocusChange: ((Bool) -> Void)? = nil

    @FocusState private var isFocused: Bool

    private var progressFraction: Double? {
        guard let progress = episode.progress, !progress.completed else { return nil }
        let f = progress.fractionCompleted
        return (f > 0 && f < 1) ? f : nil
    }

    private var isWatched: Bool {
        episode.progress?.completed == true
    }

    private var episodeCode: String? {
        DetailFormatting.shortEpisodeCode(
            episode: episode.item.episodeNumber,
            absolute: episode.item.absoluteEpisodeNumber
        )
    }

    private var durationText: String? {
        DetailFormatting.durationLabel(ms: episode.item.durationMS)
    }

    private var combinedSubtitle: String? {
        switch (episodeCode, durationText) {
        case let (code?, dur?): return "\(code) · \(dur)"
        case let (code?, nil): return code
        case let (nil, dur?): return dur
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            cardTrigger
                .buttonStyle(.card)
                .buttonBorderShape(.roundedRectangle(radius: LuneRadius.lg))
                .focused($isFocused)
                .onChange(of: isFocused) { _, focused in
                    onFocusChange?(focused)
                }
                .contextMenu {
                    Button(action: onPlay) {
                        Label(
                            progressFraction != nil ? "Resume Episode" : "Play Episode",
                            systemImage: "play.fill"
                        )
                    }
                    if progressFraction != nil {
                        Button(action: onStartOver) {
                            Label("Start Over", systemImage: "arrow.counterclockwise")
                        }
                    }
                    Button(action: onToggleWatched) {
                        Label(
                            isWatched ? "Mark Unwatched" : "Mark Watched",
                            systemImage: isWatched ? "eye.slash" : "checkmark.circle"
                        )
                    }
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(episode.item.title)
                    .font(LuneFont.cardTitle)
                    .tracking(LuneFont.Tracking.cardTitle)
                    .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.ink)
                    .lineLimit(1)

                if let combinedSubtitle {
                    Text(combinedSubtitle)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .opacity(isFocused ? 1.0 : 0.65)
                        .luneTabular()
                        .lineLimit(1)
                }
            }
            .frame(width: 460, alignment: .leading)
        }
        .frame(width: 460, alignment: .leading)
    }

    @ViewBuilder
    private var cardTrigger: some View {
        if let onSelect {
            Button(action: onSelect) {
                cardArtwork
            }
        } else {
            NavigationLink(value: AppDestination.item(id: episode.item.id)) {
                cardArtwork
            }
        }
    }

    private var cardArtwork: some View {
        ZStack(alignment: .bottom) {
            LuneArtworkImage(
                path: episode.item.backdropURL ?? episode.item.posterURL ?? fallbackBackdropPath,
                alignment: .top,
                fallbackMarkSize: 56
            )
            .frame(width: 460, height: 259)

            if progressFraction != nil {
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.45)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 56)
                .allowsHitTesting(false)
            }

            VStack {
                // Top-left and top-right overlays share one height and vertical centre.
                HStack(alignment: .center, spacing: 8) {
                    if isCurrentEpisode {
                        LunePosterBadge("Current", style: .standard)
                    }
                    Spacer(minLength: 0)
                    if let durationText {
                        LunePosterBadge(durationText)
                    }
                    if isWatched {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                            Text("Watched")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(LuneColor.onMedia)
                        .padding(.horizontal, 10)
                        .frame(height: LunePosterBadge.height)
                        .background(Color.black.opacity(0.62), in: Capsule())
                        .glassEffect(.clear, in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                        )
                    }
                }
                .padding(14)
                Spacer(minLength: 0)
            }

            if let progressFraction {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.black.opacity(0.65))
                        Rectangle()
                            .fill(LuneColor.accent)
                            .frame(width: proxy.size.width * progressFraction)
                    }
                }
                .frame(height: 4)
            }
        }
        .frame(width: 460, height: 259)
        .clipped()
    }
}

/// Clickable Liquid Glass pill linking to local Discover (`genre` / `studio`).
struct DiscoverGlassPillLink: View {
    let kind: DiscoverFilterKind
    let value: String
    let systemImage: String?

    @FocusState private var isFocused: Bool

    init(kind: DiscoverFilterKind, value: String, systemImage: String? = nil) {
        self.kind = kind
        self.value = value
        self.systemImage = systemImage
    }

    var body: some View {
        NavigationLink(value: AppDestination.discover(kind: kind, value: value)) {
            Group {
                if let systemImage {
                    Label(value, systemImage: systemImage)
                } else {
                    Text(value)
                }
            }
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(isFocused ? LuneColor.onAccent : LuneColor.ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .focused($isFocused)
    }
}

/// Apple TV+-style 3-line synopsis button that smoothly expands inline in Liquid Glass
/// without presenting an opaque full-screen modal.
///
/// Only a synopsis that is actually cut off at 3 lines can take focus and expand: a short one is
/// plain text, so it is never a focus stop that opens to the same text with "LESS" under it.
struct ExpandableSynopsisButton: View {
    let text: String

    @State private var isExpanded = false
    @State private var clampedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0
    @FocusState private var isFocused: Bool

    private var isTruncated: Bool {
        fullHeight > clampedHeight + 1
    }

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                isExpanded.toggle()
            }
        } label: {
            VStack(alignment: .leading, spacing: isExpanded ? 12 : 6) {
                Text(text)
                    .font(LuneFont.body)
                    .foregroundStyle((isExpanded || isFocused) ? LuneColor.ink : LuneColor.inkSecondary)
                    .lineSpacing(isExpanded ? 6 : 5)
                    .lineLimit(isExpanded ? nil : 3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: isExpanded ? 1080 : 920, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: isExpanded)
                    .background(alignment: .topLeading) {
                        // The same text without the line limit, to tell whether 3 lines cut it off.
                        if !isExpanded {
                            Text(text)
                                .font(LuneFont.body)
                                .lineSpacing(5)
                                .fixedSize(horizontal: false, vertical: true)
                                .hidden()
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if !isExpanded { clampedHeight = height }
                    }

                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Text(isExpanded ? "LESS" : "MORE")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(1.2)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundStyle(LuneColor.ink.opacity(0.85))
                .opacity((isFocused || isExpanded) ? 1 : 0)
            }
            .frame(maxWidth: isExpanded ? 1080 : 920, alignment: .leading)
            .padding(.horizontal, isExpanded ? 22 : 14)
            .padding(.vertical, isExpanded ? 16 : 10)
            .background {
                if isExpanded {
                    Color.clear
                        .glassEffect(
                            .regular,
                            in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                        )
                } else {
                    RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                        .fill(LuneColor.tone.opacity(isFocused ? 0.09 : 0))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                    .strokeBorder(
                        LuneColor.tone.opacity(isExpanded ? (isFocused ? 0.34 : 0.16) : (isFocused ? 0.22 : 0)),
                        lineWidth: 1
                    )
            )
            .animation(.easeOut(duration: 0.16), value: isFocused)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .disabled(!isTruncated && !isExpanded)
        .focused($isFocused)
        .padding(.horizontal, isExpanded ? 0 : -14)
        .padding(.vertical, isExpanded ? 0 : -10)
    }
}
