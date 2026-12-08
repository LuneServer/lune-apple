import SwiftUI
import LuneKit
import LuneUI

/// A series poster that opens the series page. Pass `width` for shelves; nil fills a grid column.
struct SeriesPosterButton: View {
    let series: SeriesSummaryDTO
    var subtitle: String?
    var isWatched = false
    var width: CGFloat?

    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate

    var body: some View {
        let badges = LuneShellFormat.posterBadges(
            for: series,
            enabled: session.currentUser?.preferences.posterBadges,
            sources: session.activeRatingSources
        )
        let subtitle = subtitle ?? LuneShellFormat.cardSubtitle(for: series)
        Button {
            navigate(.series(libraryID: series.libraryID, title: series.title))
        } label: {
            if let width {
                PosterCard(title: series.title, subtitle: subtitle, artworkPath: series.posterURL, badges: badges, isWatched: isWatched, width: width)
            } else {
                FlexiblePosterCard(title: series.title, subtitle: subtitle, artworkPath: series.posterURL, badges: badges, isWatched: isWatched)
            }
        }
        .buttonStyle(.plain)
    }
}

/// A film / episode poster that opens the item page. Episodes show their series title.
struct ItemPosterButton: View {
    let item: MediaItemSummaryDTO
    var title: String?
    var subtitle: String?
    var width: CGFloat?

    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate

    var body: some View {
        let badges = LuneShellFormat.posterBadges(
            for: item,
            enabled: session.currentUser?.preferences.posterBadges,
            sources: session.activeRatingSources
        )
        let title = title ?? (item.kind == "episode" ? (item.seriesTitle ?? item.title) : item.title)
        let subtitle = subtitle ?? LuneShellFormat.cardSubtitle(for: item)
        Button {
            navigate(.item(id: item.id))
        } label: {
            if let width {
                PosterCard(title: title, subtitle: subtitle, artworkPath: item.posterURL, badges: badges, width: width)
            } else {
                FlexiblePosterCard(title: title, subtitle: subtitle, artworkPath: item.posterURL, badges: badges)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Series-or-item entries returned by Discover and Search.
enum CatalogEntry: Identifiable, Sendable, Hashable {
    case series(SeriesSummaryDTO)
    case item(MediaItemSummaryDTO)

    var id: String {
        switch self {
        case let .series(s): return "series:\(s.id)"
        case let .item(i): return "item:\(i.id)"
        }
    }
}

struct CatalogEntryCard: View {
    let entry: CatalogEntry
    var width: CGFloat?

    var body: some View {
        switch entry {
        case let .series(series): SeriesPosterButton(series: series, width: width)
        case let .item(item): ItemPosterButton(item: item, width: width)
        }
    }
}
