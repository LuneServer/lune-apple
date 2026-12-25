import Foundation

public struct SeriesSummaryDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(libraryID)::\(title)" }
    public let libraryID: String
    public let libraryKind: String?
    public let title: String
    public let originalTitle: String?
    public let year: Int?
    public let rating: Double?
    /// TMDB vote count behind `rating`; `nil` when unknown (or from servers that predate it).
    public let ratingVotes: Int?
    public let externalRatings: ExternalRatingsDTO?
    public let contentRating: String?
    public let genres: [String]?
    public let overview: String?
    public let videoWidth: Int?
    public let videoHeight: Int?
    public let videoHDR: String?
    public let seasonCount: Int
    public let episodeCount: Int
    public let dualAudio: Bool?
    public let posterURL: String?
    public let backdropURL: String?
    public let latestAddedAt: Date

    public init(
        libraryID: String,
        libraryKind: String? = nil,
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        rating: Double? = nil,
        ratingVotes: Int? = nil,
        externalRatings: ExternalRatingsDTO? = nil,
        contentRating: String? = nil,
        genres: [String]? = nil,
        overview: String? = nil,
        videoWidth: Int? = nil,
        videoHeight: Int? = nil,
        videoHDR: String? = nil,
        seasonCount: Int,
        episodeCount: Int,
        dualAudio: Bool? = nil,
        posterURL: String? = nil,
        backdropURL: String? = nil,
        latestAddedAt: Date
    ) {
        self.libraryID = libraryID
        self.libraryKind = libraryKind
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.rating = rating
        self.ratingVotes = ratingVotes
        self.externalRatings = externalRatings
        self.contentRating = contentRating
        self.genres = genres
        self.overview = overview
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.videoHDR = videoHDR
        self.seasonCount = seasonCount
        self.episodeCount = episodeCount
        self.dualAudio = dualAudio
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.latestAddedAt = latestAddedAt
    }

    enum CodingKeys: String, CodingKey {
        case title, year, rating, genres, overview
        case libraryID = "library_id"
        case libraryKind = "library_kind"
        case originalTitle = "original_title"
        case ratingVotes = "rating_votes"
        case externalRatings = "external_ratings"
        case contentRating = "content_rating"
        case videoWidth = "video_width"
        case videoHeight = "video_height"
        case videoHDR = "video_hdr"
        case seasonCount = "season_count"
        case episodeCount = "episode_count"
        case dualAudio = "dual_audio"
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case latestAddedAt = "latest_added_at"
    }
}

public struct ListSeriesResponse: Codable, Sendable, Hashable {
    public let series: [SeriesSummaryDTO]
    /// With `letters=true` and a title sort. nil from servers up to v0.10.2.
    public let letters: [TitleLetterDTO]?
}

public struct SeriesEpisodeDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: String { item.id }
    public let item: MediaItemSummaryDTO
    public let progress: ProgressDTO?

    public init(item: MediaItemSummaryDTO, progress: ProgressDTO? = nil) {
        self.item = item
        self.progress = progress
    }
}

public struct SeriesSeasonDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { seasonNumber }
    public let seasonNumber: Int
    public let episodes: [SeriesEpisodeDTO]

    public init(seasonNumber: Int, episodes: [SeriesEpisodeDTO]) {
        self.seasonNumber = seasonNumber
        self.episodes = episodes
    }

    public var isSpecials: Bool { seasonNumber == 0 }

    enum CodingKeys: String, CodingKey {
        case seasonNumber = "season_number"
        case episodes
    }
}

public struct SeriesDetailDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(libraryID)::\(title)" }
    public let libraryID: String
    public let libraryKind: String?
    public let representativeItemID: String?
    public let title: String
    public let originalTitle: String?
    public let overview: String?
    public let tagline: String?
    public let year: Int?
    public let rating: Double?
    /// TMDB vote count behind `rating`; `nil` when unknown (or from servers that predate it).
    public let ratingVotes: Int?
    public let externalRatings: ExternalRatingsDTO?
    public let contentRating: String?
    public let genres: [String]
    public let studios: [String]
    public let cast: [CreditPersonDTO]
    public let tmdbID: String?
    public let imdbID: String?
    public let dualAudio: Bool?
    public let posterURL: String?
    public let backdropURL: String?
    public let seasonCount: Int
    public let episodeCount: Int
    public let watchedCount: Int
    public let inWatchlist: Bool
    public let isFavorite: Bool
    public let nextUp: MediaItemSummaryDTO?
    public let seasons: [SeriesSeasonDTO]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        libraryID = try c.decode(String.self, forKey: .libraryID)
        libraryKind = try c.decodeIfPresent(String.self, forKey: .libraryKind)
        representativeItemID = try c.decodeIfPresent(String.self, forKey: .representativeItemID)
        title = try c.decode(String.self, forKey: .title)
        originalTitle = try c.decodeIfPresent(String.self, forKey: .originalTitle)
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        tagline = try c.decodeIfPresent(String.self, forKey: .tagline)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        rating = try c.decodeIfPresent(Double.self, forKey: .rating)
        ratingVotes = try c.decodeIfPresent(Int.self, forKey: .ratingVotes)
        externalRatings = try c.decodeIfPresent(ExternalRatingsDTO.self, forKey: .externalRatings)
        contentRating = try c.decodeIfPresent(String.self, forKey: .contentRating)
        genres = try c.decodeIfPresent([String].self, forKey: .genres) ?? []
        studios = try c.decodeIfPresent([String].self, forKey: .studios) ?? []
        cast = try c.decodeIfPresent([CreditPersonDTO].self, forKey: .cast) ?? []
        tmdbID = try c.decodeIfPresent(String.self, forKey: .tmdbID)
        imdbID = try c.decodeIfPresent(String.self, forKey: .imdbID)
        dualAudio = try c.decodeIfPresent(Bool.self, forKey: .dualAudio)
        posterURL = try c.decodeIfPresent(String.self, forKey: .posterURL)
        backdropURL = try c.decodeIfPresent(String.self, forKey: .backdropURL)
        seasonCount = try c.decodeIfPresent(Int.self, forKey: .seasonCount) ?? 0
        episodeCount = try c.decodeIfPresent(Int.self, forKey: .episodeCount) ?? 0
        watchedCount = try c.decodeIfPresent(Int.self, forKey: .watchedCount) ?? 0
        inWatchlist = try c.decodeIfPresent(Bool.self, forKey: .inWatchlist) ?? false
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        nextUp = try c.decodeIfPresent(MediaItemSummaryDTO.self, forKey: .nextUp)
        seasons = try c.decodeIfPresent([SeriesSeasonDTO].self, forKey: .seasons) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case title, overview, tagline, year, rating, genres, studios, cast, seasons
        case libraryID = "library_id"
        case libraryKind = "library_kind"
        case representativeItemID = "representative_item_id"
        case originalTitle = "original_title"
        case ratingVotes = "rating_votes"
        case externalRatings = "external_ratings"
        case contentRating = "content_rating"
        case tmdbID = "tmdb_id"
        case imdbID = "imdb_id"
        case dualAudio = "dual_audio"
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case seasonCount = "season_count"
        case episodeCount = "episode_count"
        case watchedCount = "watched_count"
        case inWatchlist = "in_watchlist"
        case isFavorite = "is_favorite"
        case nextUp = "next_up"
    }
}

public struct SeriesListQuery: Sendable, Hashable {
    public var libraryID: String?
    public var query: String?
    public var genre: String?
    public var person: String?
    public var studio: String?
    public var contentRating: String?
    public var minRating: Double?
    public var year: Int?
    public var decade: Int?
    public var resolution: String?
    public var hdr: Bool?
    public var dualAudio: Bool?
    public var watched: String?
    /// Servers up to v0.10.2 don't know these two and answer as if they weren't there.
    public var favorite: Bool?
    public var letters: Bool?
    public var sort: String?

    public init(
        libraryID: String? = nil,
        query: String? = nil,
        genre: String? = nil,
        person: String? = nil,
        studio: String? = nil,
        contentRating: String? = nil,
        minRating: Double? = nil,
        year: Int? = nil,
        decade: Int? = nil,
        resolution: String? = nil,
        hdr: Bool? = nil,
        dualAudio: Bool? = nil,
        watched: String? = nil,
        favorite: Bool? = nil,
        letters: Bool? = nil,
        sort: String? = nil
    ) {
        self.libraryID = libraryID
        self.query = query
        self.genre = genre
        self.person = person
        self.studio = studio
        self.contentRating = contentRating
        self.minRating = minRating
        self.year = year
        self.decade = decade
        self.resolution = resolution
        self.hdr = hdr
        self.dualAudio = dualAudio
        self.watched = watched
        self.favorite = favorite
        self.letters = letters
        self.sort = sort
    }

    public func queryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let libraryID, !libraryID.isEmpty { items.append(.init(name: "library_id", value: libraryID)) }
        if let query, !query.isEmpty { items.append(.init(name: "q", value: query)) }
        if let genre, !genre.isEmpty { items.append(.init(name: "genre", value: genre)) }
        if let person, !person.isEmpty { items.append(.init(name: "person", value: person)) }
        if let studio, !studio.isEmpty { items.append(.init(name: "studio", value: studio)) }
        if let contentRating, !contentRating.isEmpty { items.append(.init(name: "content_rating", value: contentRating)) }
        if let minRating, minRating > 0 { items.append(.init(name: "min_rating", value: String(minRating))) }
        if let year, year > 0 { items.append(.init(name: "year", value: String(year))) }
        if let decade, decade > 0 { items.append(.init(name: "decade", value: String(decade))) }
        if let resolution, !resolution.isEmpty { items.append(.init(name: "resolution", value: resolution)) }
        if let hdr, hdr { items.append(.init(name: "hdr", value: "true")) }
        if let dualAudio, dualAudio { items.append(.init(name: "dual_audio", value: "true")) }
        if let watched, !watched.isEmpty { items.append(.init(name: "watched", value: watched)) }
        if let favorite, favorite { items.append(.init(name: "favorite", value: "true")) }
        if let letters, letters { items.append(.init(name: "letters", value: "true")) }
        if let sort, !sort.isEmpty { items.append(.init(name: "sort", value: sort)) }
        return items
    }
}

public struct SeriesWatchedRequest: Codable, Sendable, Hashable {
    public let libraryID: String
    public let title: String
    public let seasonNumber: Int?
    public let completed: Bool

    public init(libraryID: String, title: String, seasonNumber: Int? = nil, completed: Bool) {
        self.libraryID = libraryID
        self.title = title
        self.seasonNumber = seasonNumber
        self.completed = completed
    }

    enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case title
        case seasonNumber = "season_number"
        case completed
    }
}

public struct SeriesBulkResponse: Codable, Sendable, Hashable {
    public let updated: Int
    public let title: String?
}

public struct NextEpisodeResponse: Codable, Sendable, Hashable {
    public let nextItem: MediaItemSummaryDTO?

    enum CodingKeys: String, CodingKey {
        case nextItem = "next_item"
    }
}

/// One Recently Added card (`GET /api/v1/libraries/{id}/recent`).
public enum RecentlyAddedEntryDTO: Codable, Sendable, Hashable, Identifiable {
    /// A movie, other video, or an episode added on its own.
    case item(MediaItemSummaryDTO, addedAt: Date, watched: Bool = false)
    /// Two or more episodes of a series added within 24 h of the newest; `latestEpisode` is the newest.
    case series(SeriesSummaryDTO, newEpisodeCount: Int, latestEpisode: MediaItemSummaryDTO, addedAt: Date, watched: Bool = false)

    public var id: String {
        switch self {
        case let .item(item, _, _): return "item:\(item.id)"
        case let .series(series, _, _, _, _): return "series:\(series.id)"
        }
    }

    public var addedAt: Date {
        switch self {
        case let .item(_, addedAt, _), let .series(_, _, _, addedAt, _): return addedAt
        }
    }

    public var watched: Bool {
        switch self {
        case let .item(_, _, watched), let .series(_, _, _, _, watched): return watched
        }
    }

    enum CodingKeys: String, CodingKey {
        case type
        case addedAt = "added_at"
        case watched
        case item
        case series
        case newEpisodeCount = "new_episode_count"
        case latestEpisode = "latest_episode"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let addedAt = try c.decode(Date.self, forKey: .addedAt)
        let watched = try c.decodeIfPresent(Bool.self, forKey: .watched) ?? false
        if try c.decode(String.self, forKey: .type) == "series" {
            self = .series(
                try c.decode(SeriesSummaryDTO.self, forKey: .series),
                newEpisodeCount: try c.decodeIfPresent(Int.self, forKey: .newEpisodeCount) ?? 0,
                latestEpisode: try c.decode(MediaItemSummaryDTO.self, forKey: .latestEpisode),
                addedAt: addedAt,
                watched: watched
            )
        } else {
            self = .item(try c.decode(MediaItemSummaryDTO.self, forKey: .item), addedAt: addedAt, watched: watched)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .item(item, addedAt, watched):
            try c.encode("item", forKey: .type)
            try c.encode(addedAt, forKey: .addedAt)
            if watched { try c.encode(true, forKey: .watched) }
            try c.encode(item, forKey: .item)
        case let .series(series, count, latest, addedAt, watched):
            try c.encode("series", forKey: .type)
            try c.encode(addedAt, forKey: .addedAt)
            if watched { try c.encode(true, forKey: .watched) }
            try c.encode(series, forKey: .series)
            try c.encode(count, forKey: .newEpisodeCount)
            try c.encode(latest, forKey: .latestEpisode)
        }
    }
}

struct RecentlyAddedResponse: Codable, Sendable, Hashable {
    let items: [RecentlyAddedEntryDTO]
}
