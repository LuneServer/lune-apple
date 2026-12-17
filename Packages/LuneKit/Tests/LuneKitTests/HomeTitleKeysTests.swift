import Foundation
import Testing
@testable import LuneKit

@Suite("Home Nothing Twice: title keys and row dedupe")
struct HomeTitleKeysTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func movie(_ id: String, library: String = "films") -> MediaItemSummaryDTO {
        MediaItemSummaryDTO(id: id, libraryID: library, kind: "movie", title: "Film \(id)", durationMS: 6_000_000, createdAt: now)
    }

    private static func episode(_ id: String, series: String?, library: String = "shows") -> MediaItemSummaryDTO {
        MediaItemSummaryDTO(
            id: id,
            libraryID: library,
            kind: "episode",
            title: "Episode \(id)",
            seriesTitle: series,
            seasonNumber: 1,
            episodeNumber: 1,
            durationMS: 1_440_000,
            createdAt: now
        )
    }

    private static func series(_ title: String, library: String = "shows") -> SeriesSummaryDTO {
        SeriesSummaryDTO(libraryID: library, title: title, seasonCount: 1, episodeCount: 8, latestAddedAt: now)
    }

    private static func upNext(_ item: MediaItemSummaryDTO) -> HomeUpNextItem {
        HomeUpNextItem(item: item, progress: nil, lastPlayedAt: now, isNextUp: true)
    }

    private static func recentSeries(_ title: String, library: String = "shows") -> RecentlyAddedEntryDTO {
        .series(series(title, library: library), newEpisodeCount: 2, latestEpisode: episode("latest-\(title)", series: title, library: library), addedAt: now)
    }

    @Test("An episode is keyed by its id and its series; a movie by its id alone")
    func itemKeys() {
        #expect(HomeTitleKeys.keys(for: Self.movie("m1")) == ["item:m1"])
        #expect(HomeTitleKeys.keys(for: Self.episode("e1", series: "Andor")) == ["item:e1", "series:shows::andor"])
        #expect(HomeTitleKeys.keys(for: Self.episode("e2", series: nil)) == ["item:e2"])
        #expect(HomeTitleKeys.keys(for: Self.episode("e3", series: "")) == ["item:e3"])
    }

    @Test("Series keys are library-scoped and case-insensitive")
    func seriesKeys() {
        #expect(HomeTitleKeys.keys(for: Self.series("ANDOR")) == ["series:shows::andor"])
        #expect(HomeTitleKeys.keys(for: Self.series("Andor", library: "anime")) == ["series:anime::andor"])
        #expect(HomeTitleKeys.keys(for: Self.recentSeries("Andor")) == ["series:shows::andor"])
        #expect(HomeTitleKeys.keys(for: RecentlyAddedEntryDTO.item(Self.movie("m1"), addedAt: Self.now)) == ["item:m1"])
    }

    @Test("Rows below the stage drop titles the stage shows, matching episodes to their series")
    func dropsStageTitles() {
        let seen = HomeSeenTitles(upNext: [Self.upNext(Self.episode("e1", series: "Andor"))])
        let rows = HomeTitleKeys.dedupeRows(
            seen: seen,
            watchlist: [Self.episode("e9", series: "andor"), Self.movie("m1")],
            recent: [
                [Self.recentSeries("Andor"), .item(Self.episode("e1", series: "Andor"), addedAt: Self.now)],
                [.item(Self.movie("m2"), addedAt: Self.now)],
            ]
        )
        #expect(rows.watchlist.map(\.id) == ["m1"])
        #expect(rows.recent[0].isEmpty)
        #expect(rows.recent[1].map(\.id) == ["item:m2"])
    }

    @Test("The visible watchlist marks its titles seen for Recently Added; the rest do not")
    func watchlistMarksVisibleOnly() {
        let rows = HomeTitleKeys.dedupeRows(
            seen: HomeSeenTitles(),
            watchlist: [Self.movie("m1"), Self.movie("m2"), Self.movie("m3")],
            watchlistVisibleCount: 2,
            recent: [[
                .item(Self.movie("m1"), addedAt: Self.now),
                .item(Self.movie("m3"), addedAt: Self.now),
            ]]
        )
        #expect(rows.watchlist.map(\.id) == ["m1", "m2"])
        #expect(rows.recent[0].map(\.id) == ["item:m3"])
    }

    @Test("Dropped watchlist titles free their slots for the next ones")
    func watchlistBackfills() {
        let rows = HomeTitleKeys.dedupeRows(
            seen: HomeSeenTitles(HomeTitleKeys.keys(for: Self.movie("m1"))),
            watchlist: [Self.movie("m1"), Self.movie("m2"), Self.movie("m3")],
            watchlistVisibleCount: 2,
            recent: []
        )
        #expect(rows.watchlist.map(\.id) == ["m2", "m3"])
    }

    @Test("The featured title counts as seen even when it isn't in the up-next queue")
    func featuredTitleIsSeen() {
        let pick = Self.movie("m7")
        let seen = HomeSeenTitles(upNext: [], featuredKeys: HomeTitleKeys.keys(for: pick))
        let rows = HomeTitleKeys.dedupeRows(seen: seen, watchlist: [pick], recent: [[.item(pick, addedAt: Self.now)]])
        #expect(rows.watchlist.isEmpty)
        #expect(rows.recent == [[]])
    }

    @Test("Nothing on the stage leaves the rows untouched, in order")
    func emptyStageKeepsRows() {
        let watchlist = [Self.movie("m1"), Self.episode("e1", series: "Andor")]
        let recent: [[RecentlyAddedEntryDTO]] = [[Self.recentSeries("Severance")], []]
        let rows = HomeTitleKeys.dedupeRows(seen: HomeSeenTitles(), watchlist: watchlist, recent: recent)
        #expect(rows.watchlist == watchlist)
        #expect(rows.recent == recent)
    }

    @Test("The daily shuffle is stable within a day, keeps every element and changes across days")
    func dailyShuffle() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let list = Array(0..<30)
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 8)))
        let evening = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 22)))
        let tomorrow = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 8)))

        let today = HomeUnwatchedPicks.dailyShuffled(list, on: morning, calendar: calendar)
        #expect(today == HomeUnwatchedPicks.dailyShuffled(list, on: evening, calendar: calendar))
        #expect(today.sorted() == list)
        #expect(today != list)
        #expect(today != HomeUnwatchedPicks.dailyShuffled(list, on: tomorrow, calendar: calendar))
        #expect(HomeUnwatchedPicks.dailyShuffled([Int](), on: morning, calendar: calendar).isEmpty)
    }

    @Test("Unwatched picks ask for unwatched films by rating")
    func picksQuery() {
        let items = Dictionary(uniqueKeysWithValues: HomeUnwatchedPicks.query.queryItems().map { ($0.name, $0.value) })
        #expect(items["kind"] == "movie")
        #expect(items["watched"] == "unwatched")
        #expect(items["sort"] == "rating")
        #expect(items["limit"] == "30")
    }
}
