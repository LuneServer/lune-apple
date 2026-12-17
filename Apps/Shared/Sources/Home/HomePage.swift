import Foundation
import LuneKit

struct HomeLibraryShelf: Identifiable, Sendable, Hashable {
    let library: LibraryDTO
    /// Server-built Recently Added cards (`GET /api/v1/libraries/{id}/recent`).
    let entries: [RecentlyAddedEntryDTO]
    var id: String { library.id }
}

struct HomeInitialData: Sendable {
    let libraries: [LibraryDTO]
    let continueItems: [ContinueWatchingItemDTO]
    let nextUpItems: [NextUpItemDTO]
    let watchlistItems: [MediaItemSummaryDTO]
    let libraryShelves: [HomeLibraryShelf]
    /// Highly rated unwatched films, in today's order: the hero's title when nothing is in progress.
    let unwatchedPicks: [MediaItemSummaryDTO]
}

/// What Home's hero features when Continue Watching / Next Up is empty (lune-web `HomeStage`):
/// a highly rated film not yet watched, else the newest arrival.
enum HomeFallbackFeature: Hashable {
    case pick(MediaItemSummaryDTO)
    case recent(RecentlyAddedEntryDTO, libraryName: String)

    /// The hero's reason for an unwatched pick (lune-web's wording).
    static let pickReason = "Not watched yet"

    /// The first unwatched pick; failing that the first Recently Added entry not yet watched,
    /// then any entry, so Home keeps a hero whenever it has something to show.
    static func choose(picks: [MediaItemSummaryDTO], shelves: [HomeLibraryShelf]) -> HomeFallbackFeature? {
        if let pick = picks.first { return .pick(pick) }
        for unwatchedOnly in [true, false] {
            for shelf in shelves {
                if let entry = shelf.entries.first(where: { !unwatchedOnly || !$0.watched }) {
                    return .recent(entry, libraryName: shelf.library.name)
                }
            }
        }
        return nil
    }

    var titleKeys: [String] {
        switch self {
        case let .pick(item): return HomeTitleKeys.keys(for: item)
        case let .recent(entry, _): return HomeTitleKeys.keys(for: entry)
        }
    }
}

/// Home's rows below the hero and the Continue Watching / Next Up rows, after the Nothing Twice
/// pass: each leaves out what the stage and the rows above it already show.
struct HomeRows {
    let watchlist: [MediaItemSummaryDTO]
    /// Every library's shelf, in order; a shelf whose entries all appear higher up comes back
    /// empty and is hidden (not padded).
    let shelves: [HomeLibraryShelf]

    init(
        upNext: [HomeUpNextItem],
        fallback: HomeFallbackFeature?,
        watchlist: [MediaItemSummaryDTO],
        shelves: [HomeLibraryShelf]
    ) {
        // The hero only falls back when the queue is empty, so its title is either one of the
        // up-next entries or the fallback feature.
        let seen = HomeSeenTitles(upNext: upNext, featuredKeys: upNext.isEmpty ? fallback?.titleKeys ?? [] : [])
        let rows = HomeTitleKeys.dedupeRows(seen: seen, watchlist: watchlist, recent: shelves.map(\.entries))
        self.watchlist = rows.watchlist
        self.shelves = zip(shelves, rows.recent).map { HomeLibraryShelf(library: $0.library, entries: $1) }
    }
}

extension HomeUnwatchedPicks {
    /// Today's picks, or nil when the request fails (callers keep what they had).
    static func fetch(client: LuneClient) async -> [MediaItemSummaryDTO]? {
        guard let response = try? await client.items(query: query) else { return nil }
        return dailyShuffled(response.items)
    }
}
