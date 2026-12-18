import SwiftUI

/// Poster overlay badge categories matching `UserPreferences.poster_badges`.
/// Default on Lune is **none** (opt-in only).
public enum LunePosterBadgeKind: String, Sendable, CaseIterable, Hashable {
    case resolution = "resolution"
    case hdr = "hdr"
    case dualAudio = "dual_audio"
    case seasons = "seasons"
    case rating = "rating"
}

/// Visual tone for a rendered poster badge.
public enum LunePosterBadgeStyle: Sendable, Hashable {
    case standard
    /// Live server activity only (a request downloading): Lunar Blue. Static facts such as
    /// `DUAL` or a settled request status are `.standard`.
    case live
    case rating
}

/// Lightweight, `LuneKit`-independent badge payload rendered on `LunePosterCard`.
public struct LunePosterBadgeItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let text: String
    public let style: LunePosterBadgeStyle
    public let systemImage: String?
    /// For a `.rating` badge: the source and score, drawn as the source's logo chip
    /// (`LuneRatingBadge`, compact) followed by the score. `text` is then its plain form
    /// ("IMDb 7.4"), used for accessibility.
    public let rating: LuneRatingBadgeItem?

    public init(
        id: String? = nil,
        text: String,
        style: LunePosterBadgeStyle = .standard,
        systemImage: String? = nil
    ) {
        self.id = id ?? text
        self.text = text
        self.style = style
        self.systemImage = systemImage
        self.rating = nil
    }

    /// A rating badge drawn with the source's logo chip (IMDb, TMDB, RT, Metacritic) and score.
    public init(rating: LuneRatingBadgeItem) {
        self.id = "rating-\(rating.id)-\(rating.value)"
        self.text = rating.plainText
        self.style = .rating
        self.systemImage = nil
        self.rating = rating
    }

    /// Convenience builder honoring the user's opt-in `enabledBadges` preference list
    /// (empty list produces no badges, matching Lune's default-clean poster design).
    public static func build(
        enabledBadges: some Collection<String>,
        resolution: String? = nil,
        hdrFormat: String? = nil,
        isDualAudio: Bool = false,
        seasonCount: Int? = nil,
        rating: LuneRatingBadgeItem? = nil
    ) -> [LunePosterBadgeItem] {
        guard !enabledBadges.isEmpty else { return [] }
        let enabled = Set(enabledBadges)
        var result: [LunePosterBadgeItem] = []

        if enabled.contains(LunePosterBadgeKind.resolution.rawValue),
           let resolution, !resolution.isEmpty {
            result.append(LunePosterBadgeItem(id: "res-\(resolution)", text: resolution, style: .standard))
        }

        if enabled.contains(LunePosterBadgeKind.hdr.rawValue),
           let hdrFormat, !hdrFormat.isEmpty {
            result.append(LunePosterBadgeItem(id: "hdr-\(hdrFormat)", text: hdrFormat, style: .standard))
        }

        if enabled.contains(LunePosterBadgeKind.dualAudio.rawValue), isDualAudio {
            result.append(LunePosterBadgeItem(id: "dual", text: "DUAL", style: .standard))
        }

        if enabled.contains(LunePosterBadgeKind.seasons.rawValue),
           let seasonCount, seasonCount > 0 {
            let label = seasonCount == 1 ? "1S" : "\(seasonCount)S"
            result.append(LunePosterBadgeItem(id: "seasons-\(seasonCount)", text: label, style: .standard))
        }

        if enabled.contains(LunePosterBadgeKind.rating.rawValue), let rating {
            result.append(LunePosterBadgeItem(rating: rating))
        }

        return result
    }
}

/// Single opt-in poster overlay badge (`4K`, `HDR`, `DV`, `DUAL`, seasons, rating).
/// Rendered with `.glassEffect(.clear, in: Capsule())` over a dark translucent backing
/// for reliable legibility over bright poster artwork.
///
/// Every poster overlay (badges and the watched check) is exactly `LunePosterBadge.height` tall
/// and sits `LunePosterBadge.inset` from the poster edges, centred on one line, so a top-left
/// badge and a top-right badge always line up.
public struct LunePosterBadge: View {
    #if os(tvOS)
    /// Shared height of every top-corner poster overlay.
    public static let height: CGFloat = 28
    /// Shared inset of top-corner poster overlays from the poster edges.
    public static let inset: CGFloat = 12
    static let iconSize: CGFloat = 11
    static let textSize: CGFloat = 14
    static let textPadding: CGFloat = 9
    static let ratingPadding: CGFloat = 6
    /// Watched checkmark glyph size.
    static let checkSize: CGFloat = 13
    #else
    /// Shared height of every top-corner poster overlay (phone / tablet posters are ~110–180 pt wide).
    public static let height: CGFloat = 20
    /// Shared inset of top-corner poster overlays from the poster edges.
    public static let inset: CGFloat = 6
    static let iconSize: CGFloat = 8
    static let textSize: CGFloat = 10
    static let textPadding: CGFloat = 6
    static let ratingPadding: CGFloat = 4
    /// Watched checkmark glyph size.
    static let checkSize: CGFloat = 9
    #endif

    public let item: LunePosterBadgeItem

    public init(_ item: LunePosterBadgeItem) {
        self.item = item
    }

    public init(
        _ text: String,
        style: LunePosterBadgeStyle = .standard,
        systemImage: String? = nil
    ) {
        self.item = LunePosterBadgeItem(text: text, style: style, systemImage: systemImage)
    }

    private var foregroundColor: Color {
        switch item.style {
        case .standard:
            return LuneColor.onMedia
        case .live:
            return LuneColor.onMediaLive
        case .rating:
            return LuneColor.onMediaWarning
        }
    }

    private var borderColor: Color {
        switch item.style {
        case .standard:
            return Color.white.opacity(0.18)
        case .live:
            return LuneColor.onMediaLive.opacity(0.45)
        case .rating:
            // Logo chips carry the colour; keep the frame neutral like the other badges.
            return item.rating == nil ? LuneColor.onMediaWarning.opacity(0.38) : Color.white.opacity(0.18)
        }
    }

    @ViewBuilder
    private var label: some View {
        if let rating = item.rating {
            LuneRatingBadge(
                rating,
                size: .compact,
                scoreColor: LuneColor.onMedia,
                labelColor: LuneColor.onMedia.opacity(0.78)
            )
        } else {
            HStack(spacing: 4) {
                if let systemImage = item.systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: Self.iconSize, weight: .semibold))
                }
                Text(item.text)
                    .font(.system(size: Self.textSize, weight: .semibold))
                    .tracking(0.4)
                    .luneTabular()
            }
            .foregroundStyle(foregroundColor)
        }
    }

    public var body: some View {
        label
            .lineLimit(1)
            .padding(.horizontal, item.rating == nil ? Self.textPadding : Self.ratingPadding)
            .frame(height: Self.height)
            .background(LuneColor.scrimInk.opacity(0.58), in: Capsule())
            .glassEffect(.clear, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.text)
    }
}

/// Compact horizontal overlay row of opt-in poster badges.
public struct LunePosterBadgeRow: View {
    public let badges: [LunePosterBadgeItem]

    public init(badges: [LunePosterBadgeItem]) {
        self.badges = badges
    }

    public var body: some View {
        if !badges.isEmpty {
            HStack(alignment: .center, spacing: 6) {
                ForEach(badges) { badge in
                    LunePosterBadge(badge)
                }
            }
        }
    }
}
