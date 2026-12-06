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
        #expect(sources([]) == [.tmdb])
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

    @Test("Effective score is the first effective source's 0–10 score")
    func effectiveScore() {
        let external = ExternalRatingsDTO(rtCritic: 91)
        #expect(RatingSource.effectiveScore(selected: [.imdb, .rtCritic], rating: 7.4, ratingVotes: nil, externalRatings: external, isEpisode: false) == 9.1)
        #expect(RatingSource.effectiveScore(selected: [.imdb], rating: 7.4, ratingVotes: 100, externalRatings: nil, isEpisode: false) == 7.4)
        #expect(RatingSource.effectiveScore(selected: [.imdb], rating: 7.4, ratingVotes: 12, externalRatings: nil, isEpisode: false) == nil)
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
}
