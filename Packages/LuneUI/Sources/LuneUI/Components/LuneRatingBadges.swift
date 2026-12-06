import SwiftUI

/// One inline rating badge (IMDb, Rotten Tomatoes Critics/Audience, Metacritic, or TMDB)
/// rendered on the Home hero banner and Item/Series detail pages.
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
}

/// Compact horizontal strip of external/community ratings designed for TV viewing distance.
public struct LuneRatingBadgesView: View {
    public let items: [LuneRatingBadgeItem]

    public init(items: [LuneRatingBadgeItem]) {
        self.items = items
    }

    public var body: some View {
        if !items.isEmpty {
            HStack(spacing: 14) {
                ForEach(items) { item in
                    badgeView(for: item)
                }
            }
        }
    }

    @ViewBuilder
    private func badgeView(for item: LuneRatingBadgeItem) -> some View {
        switch item.kind {
        case .imdb:
            HStack(spacing: 7) {
                Text("IMDb")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(red: 245 / 255, green: 197 / 255, blue: 24 / 255), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text(item.value)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(LuneColor.inkStrong)
                    .luneTabular()
            }

        case let .rtCritic(fresh):
            HStack(spacing: 6) {
                Circle()
                    .fill(fresh ? Color(red: 250 / 255, green: 50 / 255, blue: 10 / 255) : Color(red: 108 / 255, green: 194 / 255, blue: 74 / 255))
                    .frame(width: 10, height: 10)
                Text("RT")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
                Text(item.value)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(LuneColor.inkStrong)
                    .luneTabular()
            }

        case let .rtAudience(positive):
            HStack(spacing: 6) {
                Circle()
                    .fill(positive ? LuneColor.warning : LuneColor.inkMuted)
                    .frame(width: 10, height: 10)
                Text("Audience")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
                Text(item.value)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(LuneColor.inkStrong)
                    .luneTabular()
            }

        case let .metacritic(score):
            let bg: Color = score >= 61
                ? Color(red: 102 / 255, green: 204 / 255, blue: 51 / 255)
                : score >= 40
                    ? Color(red: 255 / 255, green: 204 / 255, blue: 51 / 255)
                    : Color(red: 255 / 255, green: 0, blue: 0)
            let fg: Color = score >= 40
                ? Color(red: 9 / 255, green: 9 / 255, blue: 11 / 255)
                : .white
            HStack(spacing: 6) {
                Text(item.value)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(fg)
                    .luneTabular()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(bg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text("MC")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
            }

        case .tmdb:
            // TMDB's brand chip (matching lune-web): #90CEA1 → #01B4E4 gradient, #0D253F text.
            HStack(spacing: 7) {
                Text("TMDB")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(Color(red: 13 / 255, green: 37 / 255, blue: 63 / 255))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        LinearGradient(
                            colors: [
                                Color(red: 144 / 255, green: 206 / 255, blue: 161 / 255),
                                Color(red: 1 / 255, green: 180 / 255, blue: 228 / 255)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                Text(item.value)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(LuneColor.inkStrong)
                    .luneTabular()
            }
        }
    }
}
