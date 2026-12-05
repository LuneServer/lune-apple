import Foundation

public struct TestImportConnectionRequest: Codable, Sendable, Hashable {
    public let source: String
    public let serverURL: String
    public let token: String?
    public let username: String?
    public let password: String?

    public init(
        source: String,
        serverURL: String,
        token: String? = nil,
        username: String? = nil,
        password: String? = nil
    ) {
        self.source = source
        self.serverURL = serverURL
        self.token = token
        self.username = username
        self.password = password
    }

    enum CodingKeys: String, CodingKey {
        case source, token, username, password
        case serverURL = "server_url"
    }
}

public struct RemoteImportUser: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let isAdmin: Bool

    public init(id: String, name: String, isAdmin: Bool = false) {
        self.id = id
        self.name = name
        self.isAdmin = isAdmin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        isAdmin = try c.decodeIfPresent(Bool.self, forKey: .isAdmin) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case isAdmin = "is_admin"
    }
}

public struct TestImportConnectionResult: Codable, Sendable, Hashable {
    public let ok: Bool
    public let source: String
    public let serverName: String?
    public let version: String?
    public let sectionCount: Int?
    public let users: [RemoteImportUser]
    public let message: String?

    public init(
        ok: Bool,
        source: String,
        serverName: String? = nil,
        version: String? = nil,
        sectionCount: Int? = nil,
        users: [RemoteImportUser] = [],
        message: String? = nil
    ) {
        self.ok = ok
        self.source = source
        self.serverName = serverName
        self.version = version
        self.sectionCount = sectionCount
        self.users = users
        self.message = message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decode(Bool.self, forKey: .ok)
        source = try c.decode(String.self, forKey: .source)
        serverName = try c.decodeIfPresent(String.self, forKey: .serverName)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        sectionCount = try c.decodeIfPresent(Int.self, forKey: .sectionCount)
        users = try c.decodeIfPresent([RemoteImportUser].self, forKey: .users) ?? []
        message = try c.decodeIfPresent(String.self, forKey: .message)
    }

    enum CodingKeys: String, CodingKey {
        case ok, source, version, users, message
        case serverName = "server_name"
        case sectionCount = "section_count"
    }
}

public struct WatchStateItem: Codable, Sendable, Hashable {
    public let kind: String
    public let title: String
    public let year: Int?
    public let seriesTitle: String?
    public let seasonNumber: Int?
    public let episodeNumber: Int?
    public let tmdbID: String?
    public let imdbID: String?
    public let episodeTMDBID: String?
    public let episodeIMDBID: String?
    public let positionMS: Int64
    public let durationMS: Int64?
    public let completed: Bool
    public let playCount: Int?
    public let lastPlayedAt: Date?
    public let isFavorite: Bool
    public let inWatchlist: Bool

    public init(
        kind: String,
        title: String,
        year: Int? = nil,
        seriesTitle: String? = nil,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        tmdbID: String? = nil,
        imdbID: String? = nil,
        episodeTMDBID: String? = nil,
        episodeIMDBID: String? = nil,
        positionMS: Int64 = 0,
        durationMS: Int64? = nil,
        completed: Bool = false,
        playCount: Int? = nil,
        lastPlayedAt: Date? = nil,
        isFavorite: Bool = false,
        inWatchlist: Bool = false
    ) {
        self.kind = kind
        self.title = title
        self.year = year
        self.seriesTitle = seriesTitle
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.tmdbID = tmdbID
        self.imdbID = imdbID
        self.episodeTMDBID = episodeTMDBID
        self.episodeIMDBID = episodeIMDBID
        self.positionMS = positionMS
        self.durationMS = durationMS
        self.completed = completed
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.isFavorite = isFavorite
        self.inWatchlist = inWatchlist
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        seriesTitle = try c.decodeIfPresent(String.self, forKey: .seriesTitle)
        seasonNumber = try c.decodeIfPresent(Int.self, forKey: .seasonNumber)
        episodeNumber = try c.decodeIfPresent(Int.self, forKey: .episodeNumber)
        tmdbID = try c.decodeIfPresent(String.self, forKey: .tmdbID)
        imdbID = try c.decodeIfPresent(String.self, forKey: .imdbID)
        episodeTMDBID = try c.decodeIfPresent(String.self, forKey: .episodeTMDBID)
        episodeIMDBID = try c.decodeIfPresent(String.self, forKey: .episodeIMDBID)
        positionMS = try c.decodeIfPresent(Int64.self, forKey: .positionMS) ?? 0
        durationMS = try c.decodeIfPresent(Int64.self, forKey: .durationMS)
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount)
        lastPlayedAt = try c.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        inWatchlist = try c.decodeIfPresent(Bool.self, forKey: .inWatchlist) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case kind, title, year, completed
        case seriesTitle = "series_title"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case tmdbID = "tmdb_id"
        case imdbID = "imdb_id"
        case episodeTMDBID = "episode_tmdb_id"
        case episodeIMDBID = "episode_imdb_id"
        case positionMS = "position_ms"
        case durationMS = "duration_ms"
        case playCount = "play_count"
        case lastPlayedAt = "last_played_at"
        case isFavorite = "is_favorite"
        case inWatchlist = "in_watchlist"
    }
}

public struct WatchStateExport: Codable, Sendable, Hashable {
    public let version: Int
    public let exportedAt: Date
    public let serverVersion: String?
    public let username: String?
    public let items: [WatchStateItem]

    public init(
        version: Int = 1,
        exportedAt: Date,
        serverVersion: String? = nil,
        username: String? = nil,
        items: [WatchStateItem] = []
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.serverVersion = serverVersion
        self.username = username
        self.items = items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        exportedAt = try c.decode(Date.self, forKey: .exportedAt)
        serverVersion = try c.decodeIfPresent(String.self, forKey: .serverVersion)
        username = try c.decodeIfPresent(String.self, forKey: .username)
        items = try c.decodeIfPresent([WatchStateItem].self, forKey: .items) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case version, username, items
        case exportedAt = "exported_at"
        case serverVersion = "server_version"
    }
}

public struct ImportWatchStateRequest: Codable, Sendable, Hashable {
    public let source: String
    public let serverURL: String?
    public let token: String?
    public let username: String?
    public let password: String?
    public let remoteUserID: String?
    public let data: WatchStateExport?
    public let dryRun: Bool
    public let overwrite: Bool

    public init(
        source: String,
        serverURL: String? = nil,
        token: String? = nil,
        username: String? = nil,
        password: String? = nil,
        remoteUserID: String? = nil,
        data: WatchStateExport? = nil,
        dryRun: Bool = false,
        overwrite: Bool = false
    ) {
        self.source = source
        self.serverURL = serverURL
        self.token = token
        self.username = username
        self.password = password
        self.remoteUserID = remoteUserID
        self.data = data
        self.dryRun = dryRun
        self.overwrite = overwrite
    }

    enum CodingKeys: String, CodingKey {
        case source, token, username, password, data, overwrite
        case serverURL = "server_url"
        case remoteUserID = "remote_user_id"
        case dryRun = "dry_run"
    }
}

public struct ImportMatchDetail: Codable, Sendable, Hashable {
    public let kind: String
    public let title: String
    public let seriesTitle: String?
    public let seasonNumber: Int?
    public let episodeNumber: Int?
    public let year: Int?
    public let status: String
    public let matchedItemID: String?
    public let matchedTitle: String?
    public let matchedBy: String?
    public let reason: String?

    public init(
        kind: String,
        title: String,
        seriesTitle: String? = nil,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        year: Int? = nil,
        status: String,
        matchedItemID: String? = nil,
        matchedTitle: String? = nil,
        matchedBy: String? = nil,
        reason: String? = nil
    ) {
        self.kind = kind
        self.title = title
        self.seriesTitle = seriesTitle
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.year = year
        self.status = status
        self.matchedItemID = matchedItemID
        self.matchedTitle = matchedTitle
        self.matchedBy = matchedBy
        self.reason = reason
    }

    enum CodingKeys: String, CodingKey {
        case kind, title, year, status, reason
        case seriesTitle = "series_title"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case matchedItemID = "matched_item_id"
        case matchedTitle = "matched_title"
        case matchedBy = "matched_by"
    }
}

public struct ImportWatchStateResult: Codable, Sendable, Hashable {
    public let source: String
    public let dryRun: Bool
    public let overwrite: Bool
    public let totalSourceItems: Int
    public let matched: Int
    public let unmatched: Int
    public let applied: Int
    public let skipped: Int
    public let progressUpdated: Int
    public let favoritesAdded: Int
    public let watchlistAdded: Int
    public let details: [ImportMatchDetail]
    public let detailsTruncated: Bool

    public init(
        source: String,
        dryRun: Bool = false,
        overwrite: Bool = false,
        totalSourceItems: Int = 0,
        matched: Int = 0,
        unmatched: Int = 0,
        applied: Int = 0,
        skipped: Int = 0,
        progressUpdated: Int = 0,
        favoritesAdded: Int = 0,
        watchlistAdded: Int = 0,
        details: [ImportMatchDetail] = [],
        detailsTruncated: Bool = false
    ) {
        self.source = source
        self.dryRun = dryRun
        self.overwrite = overwrite
        self.totalSourceItems = totalSourceItems
        self.matched = matched
        self.unmatched = unmatched
        self.applied = applied
        self.skipped = skipped
        self.progressUpdated = progressUpdated
        self.favoritesAdded = favoritesAdded
        self.watchlistAdded = watchlistAdded
        self.details = details
        self.detailsTruncated = detailsTruncated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(String.self, forKey: .source)
        dryRun = try c.decodeIfPresent(Bool.self, forKey: .dryRun) ?? false
        overwrite = try c.decodeIfPresent(Bool.self, forKey: .overwrite) ?? false
        totalSourceItems = try c.decodeIfPresent(Int.self, forKey: .totalSourceItems) ?? 0
        matched = try c.decodeIfPresent(Int.self, forKey: .matched) ?? 0
        unmatched = try c.decodeIfPresent(Int.self, forKey: .unmatched) ?? 0
        applied = try c.decodeIfPresent(Int.self, forKey: .applied) ?? 0
        skipped = try c.decodeIfPresent(Int.self, forKey: .skipped) ?? 0
        progressUpdated = try c.decodeIfPresent(Int.self, forKey: .progressUpdated) ?? 0
        favoritesAdded = try c.decodeIfPresent(Int.self, forKey: .favoritesAdded) ?? 0
        watchlistAdded = try c.decodeIfPresent(Int.self, forKey: .watchlistAdded) ?? 0
        details = try c.decodeIfPresent([ImportMatchDetail].self, forKey: .details) ?? []
        detailsTruncated = try c.decodeIfPresent(Bool.self, forKey: .detailsTruncated) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case source, overwrite, matched, unmatched, applied, skipped, details
        case dryRun = "dry_run"
        case totalSourceItems = "total_source_items"
        case progressUpdated = "progress_updated"
        case favoritesAdded = "favorites_added"
        case watchlistAdded = "watchlist_added"
        case detailsTruncated = "details_truncated"
    }
}
