import Foundation
import Testing
@testable import LuneKit

@Suite("Effective rating rule")
struct EffectiveRatingTests {
    let decoder = LuneDateCoding.makeDecoder()

    private func sources(
        _ selected: [RatingSource],
        rating: Double? = 7.4,
        votes: Int? = nil,
        imdb: Double? = nil,
        rtCritic: Int? = nil,
        episode: Bool = false
    ) -> [RatingSource] {
        RatingSource.effectiveSources(
            selected: selected,
            rating: rating,
            ratingVotes: votes,
            externalRatings: ExternalRatingsDTO(imdb: imdb, rtCritic: rtCritic),
            isEpisode: episode
        )
    }

    @Test("No selected sources means no rating, not the TMDB fallback")
    func emptySelectionShowsNothing() {
        #expect(sources([], rating: 7.4, votes: 500) == [])
        #expect(sources([], rating: 7.4, votes: nil) == [])
        #expect(sources([], rating: 7.4, votes: 50, episode: true) == [])
    }

    @Test("Selected sources with a value show in the user's order")
    func selectedInOrder() {
        #expect(sources([.imdb, .rtCritic], imdb: 8.1, rtCritic: 91) == [.imdb, .rtCritic])
        #expect(sources([.imdb, .rtCritic], imdb: nil, rtCritic: 91) == [.rtCritic])
        // TMDB is not a fallback when another selected source has a value.
        #expect(sources([.imdb], votes: 5000, imdb: 8.1) == [.imdb])
    }

    @Test("TMDB stands in when no selected source has a value and votes are unknown or enough")
    func tmdbFallback() {
        #expect(sources([.imdb]) == [.tmdb])
        #expect(sources([.imdb], votes: 50) == [.tmdb])
        #expect(sources([.imdb], votes: 49) == [])
        #expect(sources([.imdb], rating: nil) == [])
    }

    @Test("Episodes need 10 TMDB votes for the fallback")
    func episodeThreshold() {
        #expect(sources([.imdb], votes: 10, episode: true) == [.tmdb])
        #expect(sources([.imdb], votes: 9, episode: true) == [])
        #expect(RatingSource.tmdbFallbackMinimumVotes(isEpisode: true) == 10)
        #expect(RatingSource.tmdbFallbackMinimumVotes(isEpisode: false) == 50)
    }

    @Test("A selected TMDB shows regardless of votes")
    func selectedTMDB() {
        #expect(sources([.imdb, .tmdb], votes: 3) == [.tmdb])
        #expect(sources([.tmdb, .imdb], votes: 3, imdb: 6.5) == [.tmdb, .imdb])
    }

    @Test("rating_votes and Discover external_ratings decode, and are optional")
    func decoding() throws {
        let item = try decoder.decode(AnnotatedDiscoverItem.self, from: Data("""
        {"media_type":"movie","tmdb_id":603,"title":"The Matrix","rating":8.2,"rating_votes":26000,
         "external_ratings":{"imdb":8.7},"is_anime":false,"in_library":false}
        """.utf8))
        #expect(item.ratingVotes == 26000)
        #expect(item.externalRatings?.imdb == 8.7)

        let old = try decoder.decode(AnnotatedDiscoverItem.self, from: Data("""
        {"media_type":"movie","tmdb_id":603,"title":"The Matrix","rating":8.2,"is_anime":false,"in_library":false}
        """.utf8))
        #expect(old.ratingVotes == nil)
        #expect(old.externalRatings == nil)

        let summary = try decoder.decode(MediaItemSummaryDTO.self, from: Data("""
        {"id":"a","library_id":"l","kind":"episode","title":"Pilot","duration_ms":1000,
         "rating":7.0,"rating_votes":4,"created_at":"2026-01-01T00:00:00Z"}
        """.utf8))
        #expect(summary.ratingVotes == 4)
    }

    @Test("Discover paging follows next_page / has_more, else page + 1")
    func discoverPaging() throws {
        let multi = try decoder.decode(DiscoverResult.self, from: Data("""
        {"results":[],"page":1,"total_pages":40,"next_page":4,"has_more":true}
        """.utf8))
        #expect(multi.resolvedNextPage(requested: 1) == 4)
        #expect(multi.resolvedHasMore)

        let end = try decoder.decode(DiscoverResult.self, from: Data("""
        {"results":[],"page":38,"total_pages":40,"has_more":false}
        """.utf8))
        #expect(!end.resolvedHasMore)

        let old = try decoder.decode(DiscoverResult.self, from: Data("""
        {"results":[],"page":2,"total_pages":3}
        """.utf8))
        #expect(old.resolvedNextPage(requested: 2) == 3)
        #expect(old.resolvedHasMore)
    }

    @Test("Active sources: hide all stays empty; picked but unavailable sources fall back to TMDB")
    func activeSources() {
        #expect(RatingSource.active(enabled: [], available: [.imdb, .tmdb]).isEmpty)
        #expect(RatingSource.active(enabled: [.rtCritic], available: [.imdb, .tmdb]) == [.tmdb])
        #expect(RatingSource.active(enabled: [.tmdb, .imdb], available: [.imdb, .tmdb]) == [.imdb, .tmdb])
        #expect(RatingSource.active(enabled: [.rtCritic], available: [.imdb]).isEmpty)
    }
}
