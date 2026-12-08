import SwiftUI

/// One inline rating badge (IMDb, Rotten Tomatoes Critics/Audience, Metacritic, or TMDB)
/// rendered on the Home hero banner, Item/Series detail pages, the request sheet, and (compact)
/// poster overlay badges.
public struct LuneRatingBadgeItem: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case imdb
        case rtCritic(fresh: Bool)
        case rtAudience(positive: Bool)
        case metacritic(score: Int)
        case tmdb
    }

    public let id: String
    public let kind: Kind
    public let value: String

    public init(id: String, kind: Kind, value: String) {
        self.id = id
        self.kind = kind
        self.value = value
    }

    /// Plain-text form ("IMDb 7.4", "TMDB 7.4", "RT 85%", "Aud 85%", "MC 70") for subtitles and
    /// accessibility labels, where the logo chips are not drawn. Always names its source.
    public var plainText: String {
        switch kind {
        case .imdb: return "IMDb \(value)"
        case .rtCritic: return "RT \(value)"
        case .rtAudience: return "Aud \(value)"
        case .metacritic: return "MC \(value)"
        case .tmdb: return "TMDB \(value)"
        }
    }
}

/// A single rating badge: the source's logo chip (yellow IMDb, TMDB gradient, RT dot,
/// Metacritic score box) followed by the score.
///
/// `.regular` is the TV-distance size used inline on hero/detail pages; `.compact` fits inside a
/// 28 pt poster overlay badge (`LunePosterBadge`). Pass `scoreColor` when drawing over artwork
/// (e.g. `LuneColor.onMedia` on a dark poster backing), since the default ink is adaptive.
public struct LuneRatingBadge: View {
    public enum Size: Sendable, Hashable {
        case regular
        case compact
    }

    public let item: LuneRatingBadgeItem
    public let size: Size
    public let scoreColor: Color?
    public let labelColor: Color?

    public init(
        _ item: LuneRatingBadgeItem,
        size: Size = .regular,
        scoreColor: Color? = nil,
        labelColor: Color? = nil
    ) {
        self.item = item
        self.size = size
        self.scoreColor = scoreColor
        self.labelColor = labelColor
    }

    private var isCompact: Bool { size == .compact }
    #if os(tvOS)
    private var chipFont: Font { .system(size: isCompact ? 11 : 14, weight: .heavy) }
    private var scoreFont: Font { .system(size: isCompact ? 14 : 21, weight: .semibold) }
    private var labelFont: Font { .system(size: isCompact ? 12 : 16, weight: .medium) }
    private var metacriticFont: Font { .system(size: isCompact ? 12 : 15, weight: .bold) }
    private var chipHPadding: CGFloat { isCompact ? 4 : 6 }
    private var chipVPadding: CGFloat { isCompact ? 1 : 2 }
    private var chipRadius: CGFloat { isCompact ? 4 : 5 }
    private var dotSize: CGFloat { isCompact ? 8 : 10 }
    private var spacing: CGFloat { isCompact ? 5 : 7 }
    #else
    // iPhone / iPad: `.regular` sits inline with a subheadline meta line, `.compact` inside the
    // 20 pt poster overlay badge.
    private var chipFont: Font { .system(size: isCompact ? 8 : 10, weight: .heavy) }
    private var scoreFont: Font { .system(size: isCompact ? 10.5 : 15, weight: .semibold) }
    private var labelFont: Font { .system(size: isCompact ? 9 : 12, weight: .medium) }
    private var metacriticFont: Font { .system(size: isCompact ? 9 : 11, weight: .bold) }
    private var chipHPadding: CGFloat { isCompact ? 3 : 4 }
    private var chipVPadding: CGFloat { isCompact ? 1 : 1.5 }
    private var chipRadius: CGFloat { isCompact ? 3 : 4 }
    private var dotSize: CGFloat { isCompact ? 6 : 8 }
    private var spacing: CGFloat { isCompact ? 3 : 5 }
    #endif

    private var resolvedScoreColor: Color { scoreColor ?? LuneColor.inkStrong }
    private var resolvedLabelColor: Color { labelColor ?? LuneColor.inkSecondary }

    private static let obsidian = Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255)
    private static let imdbYellow = Color(red: 245 / 255, green: 197 / 255, blue: 24 / 255)
    private static let tmdbNavy = Color(red: 13 / 255, green: 37 / 255, blue: 63 / 255)
    private static let tmdbGradient = LinearGradient(
        colors: [
            Color(red: 144 / 255, green: 206 / 255, blue: 161 / 255),
            Color(red: 1 / 255, green: 180 / 255, blue: 228 / 255)
        ],
        startPoint: .leading,
        endPoint: .trailing
    )

    private var score: some View {
        Text(item.value)
            .font(scoreFont)
            .foregroundStyle(resolvedScoreColor)
            .luneTabular()
    }

    public var body: some View {
        content
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.plainText)
    }

    @ViewBuilder
    private var content: some View {
        switch item.kind {
        case .imdb:
            HStack(spacing: spacing) {
                Text("IMDb")
                    .font(chipFont)
                    .foregroundStyle(Self.obsidian)
                    .padding(.horizontal, chipHPadding)
                    .padding(.vertical, chipVPadding)
                    .background(Self.imdbYellow, in: RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
                score
            }

        case let .rtCritic(fresh):
            HStack(spacing: spacing - 1) {
                Circle()
                    .fill(fresh ? Color(red: 250 / 255, green: 50 / 255, blue: 10 / 255) : Color(red: 108 / 255, green: 194 / 255, blue: 74 / 255))
                    .frame(width: dotSize, height: dotSize)
                Text("RT")
                    .font(labelFont)
                    .foregroundStyle(resolvedLabelColor)
                score
            }

        case let .rtAudience(positive):
            HStack(spacing: spacing - 1) {
                Circle()
                    .fill(positive ? LuneColor.warning : LuneColor.inkMuted)
                    .frame(width: dotSize, height: dotSize)
                Text(isCompact ? "Aud" : "Audience")
                    .font(labelFont)
                    .foregroundStyle(resolvedLabelColor)
                score
            }

        case let .metacritic(score):
            let bg: Color = score >= 61
                ? Color(red: 102 / 255, green: 204 / 255, blue: 51 / 255)
                : score >= 40
                    ? Color(red: 255 / 255, green: 204 / 255, blue: 51 / 255)
                    : Color(red: 255 / 255, green: 0, blue: 0)
            let fg: Color = score >= 40 ? Self.obsidian : .white
            HStack(spacing: spacing - 1) {
                Text(item.value)
                    .font(metacriticFont)
                    .foregroundStyle(fg)
                    .luneTabular()
                    .padding(.horizontal, chipHPadding)
                    .padding(.vertical, chipVPadding)
                    .background(bg, in: RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
                Text("MC")
                    .font(labelFont)
                    .foregroundStyle(resolvedLabelColor)
            }

        case .tmdb:
            // TMDB's brand chip (matching lune-web): #90CEA1 → #01B4E4 gradient, #0D253F text.
            HStack(spacing: spacing) {
                Text("TMDB")
                    .font(chipFont)
                    .foregroundStyle(Self.tmdbNavy)
                    .padding(.horizontal, chipHPadding)
                    .padding(.vertical, chipVPadding)
                    .background(Self.tmdbGradient, in: RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
                score
            }
        }
    }
}

/// Compact horizontal strip of external/community ratings designed for TV viewing distance.
public struct LuneRatingBadgesView: View {
    public let items: [LuneRatingBadgeItem]

    #if os(tvOS)
    private static let spacing: CGFloat = 14
    #else
    private static let spacing: CGFloat = 10
    #endif

    public init(items: [LuneRatingBadgeItem]) {
        self.items = items
    }

    public var body: some View {
        if !items.isEmpty {
            HStack(spacing: Self.spacing) {
                ForEach(items) { item in
                    LuneRatingBadge(item)
                }
            }
        }
    }
}
