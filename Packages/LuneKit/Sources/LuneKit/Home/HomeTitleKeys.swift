import Foundation

/// "Nothing Twice" on Home: identity keys for "is this title already on the page?".
///
/// An item is keyed by its id, and an episode also by its series (library id plus the lowercased
/// series title), so a show whose episode sits in Continue Watching doesn't turn up again as a
/// series card or another episode further down. Mirrors lune-web `components/home/titleKeys.ts`.
public enum HomeTitleKeys {
    /// How many watchlist titles Home shows; only these mark titles as seen for the rows below.
    public static let watchlistVisibleCount = 15

    public static func seriesKey(libraryID: String, title: String) -> String {
        "series:\(libraryID)::\(title.lowercased())"
    }

    public static func keys(for item: MediaItemSummaryDTO) -> [String] {
        var keys = ["item:\(item.id)"]
        if item.kind == "episode", let seriesTitle = item.seriesTitle, !seriesTitle.isEmpty {
            keys.append(seriesKey(libraryID: item.libraryID, title: seriesTitle))
        }
        return keys
    }

    public static func keys(for series: SeriesSummaryDTO) -> [String] {
        [seriesKey(libraryID: series.libraryID, title: series.title)]
    }

    public static func keys(for entry: RecentlyAddedEntryDTO) -> [String] {
        switch entry {
        case let .series(series, _, _, _, _): return keys(for: series)
        case let .item(item, _, _): return keys(for: item)
        }
    }

    public static func keys(for entry: HomeUpNextItem) -> [String] {
        keys(for: entry.item)
    }

    /// The rows below the stage with everything the page has already shown left out, in page order:
    /// the watchlist drops what the stage shows, then each Recently Added shelf drops what the stage
    /// and the visible part of the watchlist show. A shelf can come back empty: hide it, don't pad it.
    ///
    /// - Parameters:
    ///   - seen: The stage's titles: the hero and the Continue Watching / Next Up rows.
    ///   - watchlist: The watchlist as fetched; the result keeps at most `watchlistVisibleCount`.
    ///   - recent: Recently Added entries per library shelf, in page order.
    public static func dedupeRows(
        seen: HomeSeenTitles,
        watchlist: [MediaItemSummaryDTO],
        watchlistVisibleCount: Int = watchlistVisibleCount,
        recent: [[RecentlyAddedEntryDTO]]
    ) -> HomeDedupedRows {
        var seen = seen
        let visibleWatchlist = Array(
            watchlist.filter { !seen.containsAny(keys(for: $0)) }.prefix(max(0, watchlistVisibleCount))
        )
        for item in visibleWatchlist { seen.insert(keys(for: item)) }
        let shelves = recent.map { entries in
            entries.filter { !seen.containsAny(keys(for: $0)) }
        }
        return HomeDedupedRows(watchlist: visibleWatchlist, recent: shelves)
    }
}

/// The titles a Home page has shown so far, built up in page order (see `HomeTitleKeys`).
public struct HomeSeenTitles: Sendable, Hashable {
    public private(set) var keys: Set<String>

    public init() {
        self.keys = []
    }

    public init<S: Sequence>(_ keys: S) where S.Element == String {
        self.keys = Set(keys)
    }

    /// The stage's titles: every Continue Watching / Next Up entry plus the featured title.
    public init(upNext: [HomeUpNextItem], featuredKeys: [String] = []) {
        self.init(upNext.flatMap(HomeTitleKeys.keys(for:)) + featuredKeys)
    }

    /// True when any of `keys` is already on the page.
    public func containsAny(_ keys: [String]) -> Bool {
        keys.contains { self.keys.contains($0) }
    }

    public mutating func insert(_ keys: [String]) {
        self.keys.formUnion(keys)
    }
}

/// Home's rows after the Nothing Twice pass (`HomeTitleKeys.dedupeRows`).
public struct HomeDedupedRows: Sendable, Hashable {
    /// The watchlist titles to show, capped at `HomeTitleKeys.watchlistVisibleCount`.
    public let watchlist: [MediaItemSummaryDTO]
    /// Recently Added entries per shelf, in the order given; an empty shelf is hidden.
    public let recent: [[RecentlyAddedEntryDTO]]
}

/// Picks for Home's hero when nothing is in progress: highly rated films this profile hasn't
/// watched, from `GET /api/v1/items?kind=movie&watched=unwatched&sort=rating` (lune-web `HomeDiscovery`).
public enum HomeUnwatchedPicks {
    /// The query lune-web uses for its picks.
    public static let query = MediaListQuery(kind: "movie", watched: "unwatched", sort: "rating", limit: 30)

    /// Same order all day, a different order tomorrow: a small seeded shuffle keyed on the calendar date.
    public static func dailyShuffled<T>(
        _ list: [T],
        on date: Date = Date(),
        calendar: Calendar = .current
    ) -> [T] {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        // Month is zero-based on the web; the exact seed only has to change once a day.
        var seed = (parts.year ?? 0) * 400 + ((parts.month ?? 1) - 1) * 32 + (parts.day ?? 1)
        var out = list
        guard out.count > 1 else { return out }
        for i in stride(from: out.count - 1, to: 0, by: -1) {
            seed = (seed &* 1_103_515_245 &+ 12_345) & 0x7fff_ffff
            out.swapAt(i, seed % (i + 1))
        }
        return out
    }
}
