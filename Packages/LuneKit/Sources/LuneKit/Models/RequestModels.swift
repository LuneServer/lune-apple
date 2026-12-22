import Foundation

public struct AnnotatedDiscoverItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(mediaType)-\(tmdbID)" }
    public let mediaType: String
    public let tmdbID: Int
    public let title: String
    public let originalTitle: String?
    public let year: Int?
    public let overview: String?
    public let posterURL: String?
    public let backdropURL: String?
    public let rating: Double?
    /// TMDB vote count behind `rating`; `nil` when unknown (or from servers that predate it).
    public let ratingVotes: Int?
    /// Cached IMDb / MDBList scores for the title, when the server has them.
    public let externalRatings: ExternalRatingsDTO?
    public let isAnime: Bool
    public let inLibrary: Bool
    public let libraryItemID: String?
    public let libraryID: String?
    public let librarySeriesTitle: String?
    public let requestID: String?
    public let requestStatus: String?

    public init(
        mediaType: String,
        tmdbID: Int,
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        overview: String? = nil,
        posterURL: String? = nil,
        backdropURL: String? = nil,
        rating: Double? = nil,
        ratingVotes: Int? = nil,
        externalRatings: ExternalRatingsDTO? = nil,
        isAnime: Bool = false,
        inLibrary: Bool = false,
        libraryItemID: String? = nil,
        libraryID: String? = nil,
        librarySeriesTitle: String? = nil,
        requestID: String? = nil,
        requestStatus: String? = nil
    ) {
        self.mediaType = mediaType
        self.tmdbID = tmdbID
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.overview = overview
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.rating = rating
        self.ratingVotes = ratingVotes
        self.externalRatings = externalRatings
        self.isAnime = isAnime
        self.inLibrary = inLibrary
        self.libraryItemID = libraryItemID
        self.libraryID = libraryID
        self.librarySeriesTitle = librarySeriesTitle
        self.requestID = requestID
        self.requestStatus = requestStatus
    }

    enum CodingKeys: String, CodingKey {
        case title, year, overview, rating
        case mediaType = "media_type"
        case tmdbID = "tmdb_id"
        case originalTitle = "original_title"
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case ratingVotes = "rating_votes"
        case externalRatings = "external_ratings"
        case isAnime = "is_anime"
        case inLibrary = "in_library"
        case libraryItemID = "library_item_id"
        case libraryID = "library_id"
        case librarySeriesTitle = "library_series_title"
        case requestID = "request_id"
        case requestStatus = "request_status"
    }
}

public struct DiscoverResult: Codable, Sendable, Hashable {
    public let results: [AnnotatedDiscoverItem]
    public let page: Int
    public let totalPages: Int
    /// The page to request next. A server filtering by a non-TMDB rating source can read several
    /// TMDB pages into one response, so this may be more than `page + 1`. `nil` at the end and on
    /// older servers.
    public let nextPage: Int?
    /// Whether `nextPage` exists. `nil` on older servers, where `page < totalPages` applies.
    public let hasMore: Bool?

    public init(
        results: [AnnotatedDiscoverItem],
        page: Int,
        totalPages: Int,
        nextPage: Int? = nil,
        hasMore: Bool? = nil
    ) {
        self.results = results
        self.page = page
        self.totalPages = totalPages
        self.nextPage = nextPage
        self.hasMore = hasMore
    }

    /// Whether another page exists (`has_more`, else `page < total_pages`).
    public var resolvedHasMore: Bool { hasMore ?? (page < totalPages) }

    /// The page to request next (`next_page`, else `page + 1`), never before `requested + 1`.
    public func resolvedNextPage(requested: Int) -> Int {
        max(nextPage ?? (page + 1), requested + 1)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.results = try c.decodeIfPresent([AnnotatedDiscoverItem].self, forKey: .results) ?? []
        self.page = try c.decodeIfPresent(Int.self, forKey: .page) ?? 1
        self.totalPages = try c.decodeIfPresent(Int.self, forKey: .totalPages) ?? 1
        self.nextPage = try c.decodeIfPresent(Int.self, forKey: .nextPage)
        self.hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore)
    }

    enum CodingKeys: String, CodingKey {
        case results, page
        case totalPages = "total_pages"
        case nextPage = "next_page"
        case hasMore = "has_more"
    }
}

public struct DiscoverQuery: Sendable, Hashable {
    public var tab: String
    public var query: String?
    public var page: Int
    public var sort: String?
    public var genre: Int?
    public var year: Int?
    public var dateFrom: String?
    public var dateTo: String?
    public var minRating: Double?
    public var language: String?

    public init(
        tab: String = "trending",
        query: String? = nil,
        page: Int = 1,
        sort: String? = nil,
        genre: Int? = nil,
        year: Int? = nil,
        dateFrom: String? = nil,
        dateTo: String? = nil,
        minRating: Double? = nil,
        language: String? = nil
    ) {
        self.tab = tab
        self.query = query
        self.page = page
        self.sort = sort
        self.genre = genre
        self.year = year
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.minRating = minRating
        self.language = language
    }

    public func queryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = [
            .init(name: "tab", value: tab),
            .init(name: "page", value: String(max(1, page)))
        ]
        if let query, !query.isEmpty { items.append(.init(name: "q", value: query)) }
        if let sort, !sort.isEmpty { items.append(.init(name: "sort", value: sort)) }
        if let genre, genre > 0 { items.append(.init(name: "genre", value: String(genre))) }
        if let year, year > 0 { items.append(.init(name: "year", value: String(year))) }
        if let dateFrom, !dateFrom.isEmpty { items.append(.init(name: "date_from", value: dateFrom)) }
        if let dateTo, !dateTo.isEmpty { items.append(.init(name: "date_to", value: dateTo)) }
        if let minRating, minRating > 0 { items.append(.init(name: "min_rating", value: String(minRating))) }
        if let language, !language.isEmpty { items.append(.init(name: "language", value: language)) }
        return items
    }
}

public struct MediaRequestDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let userID: String
    public let username: String
    public let displayName: String
    public let mediaType: String
    public let isAnime: Bool
    public let tmdbID: Int
    public let tvdbID: Int?
    public let title: String
    public let originalTitle: String?
    public let year: Int?
    public let overview: String?
    public let posterURL: String?
    public let backdropURL: String?
    public let status: String
    public let statusNote: String?
    public let externalService: String?
    public let externalID: Int?
    public let reviewedBy: String?
    /// This and `sending` are nil from servers up to v0.10.2.
    public let reviewedByName: String?
    public let reviewedAt: Date?
    public let createdAt: Date
    public let updatedAt: Date
    /// On its way to Radarr or Sonarr this moment; the status is still the one from before.
    public let sending: Bool?

    enum CodingKeys: String, CodingKey {
        case id, username, title, year, overview, status, sending
        case userID = "user_id"
        case displayName = "display_name"
        case mediaType = "media_type"
        case isAnime = "is_anime"
        case tmdbID = "tmdb_id"
        case tvdbID = "tvdb_id"
        case originalTitle = "original_title"
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case statusNote = "status_note"
        case externalService = "external_service"
        case externalID = "external_id"
        case reviewedBy = "reviewed_by"
        case reviewedByName = "reviewed_by_name"
        case reviewedAt = "reviewed_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct ListRequestsResponse: Codable, Sendable, Hashable {
    public let requests: [MediaRequestDTO]
    public let pendingCount: Int
    /// nil from servers up to v0.10.2, which can't page this list.
    public let hasMore: Bool?

    public init(requests: [MediaRequestDTO], pendingCount: Int, hasMore: Bool? = nil) {
        self.requests = requests
        self.pendingCount = pendingCount
        self.hasMore = hasMore
    }

    enum CodingKeys: String, CodingKey {
        case requests
        case pendingCount = "pending_count"
        case hasMore = "has_more"
    }
}

public struct CreateRequestPayload: Codable, Sendable, Hashable {
    public let mediaType: String
    public let tmdbID: Int
    public let isAnime: Bool?

    public init(mediaType: String, tmdbID: Int, isAnime: Bool? = nil) {
        self.mediaType = mediaType
        self.tmdbID = tmdbID
        self.isAnime = isAnime
    }

    enum CodingKeys: String, CodingKey {
        case mediaType = "media_type"
        case tmdbID = "tmdb_id"
        case isAnime = "is_anime"
    }
}
