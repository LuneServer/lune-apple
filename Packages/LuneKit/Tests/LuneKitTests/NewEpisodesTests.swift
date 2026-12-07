import Foundation
import Testing
@testable import LuneKit

@Suite("New episodes: Next Up activity and Recently Added")
struct NewEpisodesTests {
    private static func episode(_ id: String, series: String, episode: Int, createdAt: Date) -> MediaItemSummaryDTO {
        MediaItemSummaryDTO(
            id: id,
            libraryID: "lib",
            kind: "episode",
            title: "Episode \(episode)",
            seriesTitle: series,
            seasonNumber: 1,
            episodeNumber: episode,
            durationMS: 1_440_000,
            createdAt: createdAt
        )
    }

    @Test("NextUpItemDTO decodes activity_at and new_episode, and older servers without them")
    func nextUpDecoding() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let item = #"{"id":"ep-2","library_id":"lib","kind":"episode","title":"Followup","duration_ms":1000,"created_at":"2026-12-05T20:18:06Z"}"#
        let current = try decoder.decode(NextUpItemDTO.self, from: Data("""
        {"item":\(item),"last_played_at":"2026-11-28T20:28:07Z","activity_at":"2026-12-05T20:18:06Z","new_episode":true}
        """.utf8))
        #expect(current.newEpisode)
        #expect(current.activityAt == current.item.createdAt)
        #expect(current.sortDate == current.item.createdAt)

        let legacy = try decoder.decode(NextUpItemDTO.self, from: Data("""
        {"item":\(item),"last_played_at":"2026-11-28T20:28:07Z"}
        """.utf8))
        #expect(!legacy.newEpisode)
        #expect(legacy.activityAt == nil)
        #expect(legacy.sortDate == legacy.lastPlayedAt)
    }

    @Test("A newly added episode of a caught-up show leads the merged Continue Watching shelf")
    func newEpisodeLeadsMergedShelf() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let inProgress = Self.episode("weekly-3", series: "Weekly", episode: 3, createdAt: now.addingTimeInterval(-90 * 86_400))
        let newEpisode = Self.episode("caught-2", series: "Caught Up", episode: 2, createdAt: now.addingTimeInterval(-600))
        let backlog = Self.episode("backlog-2", series: "Backlog", episode: 2, createdAt: now.addingTimeInterval(-90 * 86_400))

        let merged = LuneClient.combineContinueWatching(
            [ContinueWatchingItemDTO(
                item: inProgress,
                progress: ProgressDTO(itemID: "weekly-3", positionMS: 1000, durationMS: 1_440_000, completed: false, playCount: 0, lastPlayedAt: now.addingTimeInterval(-86_400))
            )],
            nextUp: [
                NextUpItemDTO(item: backlog, lastPlayedAt: now.addingTimeInterval(-5 * 86_400)),
                NextUpItemDTO(item: newEpisode, lastPlayedAt: now.addingTimeInterval(-7 * 86_400), activityAt: newEpisode.createdAt, newEpisode: true),
            ]
        )
        #expect(merged.map(\.id) == ["caught-2", "weekly-3", "backlog-2"])
        #expect(merged[0].lastPlayedAt == now.addingTimeInterval(-7 * 86_400))
    }

    @Test("RecentlyAddedEntryDTO decodes item and series cards and round-trips")
    func recentlyAddedDecoding() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let encoder = LuneDateCoding.makeEncoder()
        let json = """
        {"items":[
          {"type":"item","added_at":"2026-12-05T20:18:06Z","watched":true,
           "item":{"id":"caught-2","library_id":"lib","kind":"episode","title":"Followup","series_title":"Caught Up","season_number":1,"episode_number":2,"duration_ms":1000,"created_at":"2026-12-05T20:18:06Z"}},
          {"type":"series","added_at":"2026-12-05T18:28:06Z","new_episode_count":3,
           "series":{"library_id":"lib","title":"Season Drop","season_count":1,"episode_count":3,"latest_added_at":"2026-12-05T18:28:06Z"},
           "latest_episode":{"id":"drop-1","library_id":"lib","kind":"episode","title":"Part 1","series_title":"Season Drop","season_number":1,"episode_number":1,"duration_ms":1000,"created_at":"2026-12-05T18:28:06Z"}}
        ]}
        """
        let response = try decoder.decode(RecentlyAddedResponse.self, from: Data(json.utf8))
        #expect(response.items.count == 2)
        guard case let .item(item, _, itemWatched) = response.items[0] else {
            Issue.record("expected an item card first")
            return
        }
        #expect(item.id == "caught-2")
        #expect(itemWatched == true)
        #expect(response.items[0].watched == true)
        guard case let .series(series, count, latest, addedAt, seriesWatched) = response.items[1] else {
            Issue.record("expected a series card second")
            return
        }
        #expect(series.title == "Season Drop")
        #expect(count == 3)
        #expect(latest.id == "drop-1")
        #expect(addedAt == response.items[1].addedAt)
        #expect(seriesWatched == false)
        #expect(response.items[1].watched == false)
        #expect(response.items[1].id == "series:lib::Season Drop")

        let roundTrip = try decoder.decode(RecentlyAddedResponse.self, from: try encoder.encode(response))
        #expect(roundTrip == response)
    }
}
