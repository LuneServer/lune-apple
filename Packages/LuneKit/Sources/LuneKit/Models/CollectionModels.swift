import Foundation

/// Compact collection reference attached to `MediaItemDetailDTO.collections`.
public struct CollectionSummaryDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let posterURL: String?
    public let itemCount: Int

    public init(
        id: String,
        name: String,
        posterURL: String? = nil,
        itemCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.posterURL = posterURL
        self.itemCount = itemCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        posterURL = try c.decodeIfPresent(String.self, forKey: .posterURL)
        itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case posterURL = "poster_url"
        case itemCount = "item_count"
    }
}

public typealias CollectionRefDTO = CollectionSummaryDTO

/// Full collection representation returned by `GET /api/v1/collections`.
public struct CollectionDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let sortName: String?
    public let overview: String?
    public let posterURL: String?
    public let backdropURL: String?
    public let tmdbCollectionID: Int?
    public let source: String
    public let itemCount: Int
    public let createdAt: Date?
    public let updatedAt: Date?

    public init(
        id: String,
        name: String,
        sortName: String? = nil,
        overview: String? = nil,
        posterURL: String? = nil,
        backdropURL: String? = nil,
        tmdbCollectionID: Int? = nil,
        source: String = "manual",
        itemCount: Int = 0,
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.sortName = sortName
        self.overview = overview
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.tmdbCollectionID = tmdbCollectionID
        self.source = source
        self.itemCount = itemCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        sortName = try c.decodeIfPresent(String.self, forKey: .sortName)
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        posterURL = try c.decodeIfPresent(String.self, forKey: .posterURL)
        backdropURL = try c.decodeIfPresent(String.self, forKey: .backdropURL)
        tmdbCollectionID = try c.decodeIfPresent(Int.self, forKey: .tmdbCollectionID)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "manual"
        itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, overview, source
        case sortName = "sort_name"
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case tmdbCollectionID = "tmdb_collection_id"
        case itemCount = "item_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

/// Collection detail returned by `GET /api/v1/collections/{id}`.
public struct CollectionDetailDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let sortName: String?
    public let overview: String?
    public let posterURL: String?
    public let backdropURL: String?
    public let tmdbCollectionID: Int?
    public let source: String
    public let itemCount: Int
    public let createdAt: Date?
    public let updatedAt: Date?
    public let items: [MediaItemSummaryDTO]

    public init(
        id: String,
        name: String,
        sortName: String? = nil,
        overview: String? = nil,
        posterURL: String? = nil,
        backdropURL: String? = nil,
        tmdbCollectionID: Int? = nil,
        source: String = "manual",
        itemCount: Int = 0,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        items: [MediaItemSummaryDTO] = []
    ) {
        self.id = id
        self.name = name
        self.sortName = sortName
        self.overview = overview
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.tmdbCollectionID = tmdbCollectionID
        self.source = source
        self.itemCount = itemCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.items = items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        sortName = try c.decodeIfPresent(String.self, forKey: .sortName)
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        posterURL = try c.decodeIfPresent(String.self, forKey: .posterURL)
        backdropURL = try c.decodeIfPresent(String.self, forKey: .backdropURL)
        tmdbCollectionID = try c.decodeIfPresent(Int.self, forKey: .tmdbCollectionID)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "manual"
        itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        items = try c.decodeIfPresent([MediaItemSummaryDTO].self, forKey: .items) ?? []
    }

    public var collection: CollectionDTO {
        CollectionDTO(
            id: id,
            name: name,
            sortName: sortName,
            overview: overview,
            posterURL: posterURL,
            backdropURL: backdropURL,
            tmdbCollectionID: tmdbCollectionID,
            source: source,
            itemCount: itemCount,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, name, overview, source, items
        case sortName = "sort_name"
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case tmdbCollectionID = "tmdb_collection_id"
        case itemCount = "item_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct ListCollectionsResponse: Codable, Sendable, Hashable {
    public let collections: [CollectionDTO]
    public let total: Int
    public let limit: Int
    public let offset: Int

    public init(
        collections: [CollectionDTO] = [],
        total: Int = 0,
        limit: Int = 50,
        offset: Int = 0
    ) {
        self.collections = collections
        self.total = total
        self.limit = limit
        self.offset = offset
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collections = try c.decodeIfPresent([CollectionDTO].self, forKey: .collections) ?? []
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? collections.count
        limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? 50
        offset = try c.decodeIfPresent(Int.self, forKey: .offset) ?? 0
    }
}
