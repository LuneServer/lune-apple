import Foundation

public struct ScanErrorSample: Codable, Sendable, Hashable {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

public struct ScanStatus: Codable, Sendable, Hashable {
    public let libraryID: String
    public let running: Bool
    public let scanned: Int
    public let added: Int
    public let updated: Int
    public let removed: Int
    public let skipped: Int
    public let errors: Int
    public let lastError: String?
    public let errorSamples: [ScanErrorSample]?
    public let startedAt: Date?
    public let finishedAt: Date?

    public init(
        libraryID: String,
        running: Bool,
        scanned: Int,
        added: Int,
        updated: Int,
        removed: Int,
        skipped: Int,
        errors: Int,
        lastError: String? = nil,
        errorSamples: [ScanErrorSample]? = nil,
        startedAt: Date? = nil,
        finishedAt: Date? = nil
    ) {
        self.libraryID = libraryID
        self.running = running
        self.scanned = scanned
        self.added = added
        self.updated = updated
        self.removed = removed
        self.skipped = skipped
        self.errors = errors
        self.lastError = lastError
        self.errorSamples = errorSamples
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    enum CodingKeys: String, CodingKey {
        case running, scanned, added, updated, removed, skipped, errors
        case libraryID = "library_id"
        case lastError = "last_error"
        case errorSamples = "error_samples"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }
}

public struct LibraryDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let kind: String
    public let rootPath: String?
    public let itemCount: Int
    public let scan: ScanStatus
    public let createdAt: Date

    public init(
        id: String,
        name: String,
        kind: String,
        rootPath: String? = nil,
        itemCount: Int,
        scan: ScanStatus,
        createdAt: Date
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.rootPath = rootPath
        self.itemCount = itemCount
        self.scan = scan
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, scan
        case rootPath = "root_path"
        case itemCount = "item_count"
        case createdAt = "created_at"
    }
}

public struct LibrariesListResponse: Codable, Sendable, Hashable {
    public let libraries: [LibraryDTO]
}

public struct LibraryFacets: Codable, Sendable, Hashable {
    public let genres: [String]
    public let contentRatings: [String]
    public let years: [Int]
    public let has4K: Bool
    public let hasHDR: Bool
    public let hasDualAudio: Bool

    public init(
        genres: [String] = [],
        contentRatings: [String] = [],
        years: [Int] = [],
        has4K: Bool = false,
        hasHDR: Bool = false,
        hasDualAudio: Bool = false
    ) {
        self.genres = genres
        self.contentRatings = contentRatings
        self.years = years
        self.has4K = has4K
        self.hasHDR = hasHDR
        self.hasDualAudio = hasDualAudio
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
        self.contentRatings = try container.decodeIfPresent([String].self, forKey: .contentRatings) ?? []
        self.years = try container.decodeIfPresent([Int].self, forKey: .years) ?? []
        self.has4K = try container.decodeIfPresent(Bool.self, forKey: .has4K) ?? false
        self.hasHDR = try container.decodeIfPresent(Bool.self, forKey: .hasHDR) ?? false
        self.hasDualAudio = try container.decodeIfPresent(Bool.self, forKey: .hasDualAudio) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case genres, years
        case contentRatings = "content_ratings"
        case has4K = "has_4k"
        case hasHDR = "has_hdr"
        case hasDualAudio = "has_dual_audio"
    }
}

public struct MediaItemSummaryDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let libraryID: String
    public let kind: String
    public let title: String
    public let originalTitle: String?
    public let year: Int?
    public let seriesTitle: String?
    public let seasonNumber: Int?
    public let episodeNumber: Int?
    public let absoluteEpisodeNumber: Int?
    public let releaseGroup: String?
    public let edition: String?
    public let versionLabel: String?
    public let versionCount: Int?
    public let container: String?
    public let durationMS: Int64
    public let videoCodec: String?
    public let videoWidth: Int?
    public let videoHeight: Int?
    public let videoHDR: String?
    public let audioCodec: String?
    public let audioChannels: Int?
    public let audioLanguages: [String]?
    public let dualAudio: Bool?
    public let posterURL: String?
    public let backdropURL: String?
    public let overview: String?
    public let rating: Double?
    /// TMDB vote count behind `rating`; `nil` when unknown (or from servers that predate it).
    public let ratingVotes: Int?
    public let externalRatings: ExternalRatingsDTO?
    public let contentRating: String?
    public let genres: [String]?
    public let createdAt: Date

    public init(
        id: String,
        libraryID: String,
        kind: String,
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        seriesTitle: String? = nil,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        absoluteEpisodeNumber: Int? = nil,
        releaseGroup: String? = nil,
        edition: String? = nil,
        versionLabel: String? = nil,
        versionCount: Int? = nil,
        container: String? = nil,
        durationMS: Int64,
        videoCodec: String? = nil,
        videoWidth: Int? = nil,
        videoHeight: Int? = nil,
        videoHDR: String? = nil,
        audioCodec: String? = nil,
        audioChannels: Int? = nil,
        audioLanguages: [String]? = nil,
        dualAudio: Bool? = nil,
        posterURL: String? = nil,
        backdropURL: String? = nil,
        overview: String? = nil,
        rating: Double? = nil,
        ratingVotes: Int? = nil,
        externalRatings: ExternalRatingsDTO? = nil,
        contentRating: String? = nil,
        genres: [String]? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.libraryID = libraryID
        self.kind = kind
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.seriesTitle = seriesTitle
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.absoluteEpisodeNumber = absoluteEpisodeNumber
        self.releaseGroup = releaseGroup
        self.edition = edition
        self.versionLabel = versionLabel
        self.versionCount = versionCount
        self.container = container
        self.durationMS = durationMS
        self.videoCodec = videoCodec
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.videoHDR = videoHDR
        self.audioCodec = audioCodec
        self.audioChannels = audioChannels
        self.audioLanguages = audioLanguages
        self.dualAudio = dualAudio
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.overview = overview
        self.rating = rating
        self.ratingVotes = ratingVotes
        self.externalRatings = externalRatings
        self.contentRating = contentRating
        self.genres = genres
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, year, edition, container, overview, rating, genres
        case libraryID = "library_id"
        case originalTitle = "original_title"
        case seriesTitle = "series_title"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case absoluteEpisodeNumber = "absolute_episode_number"
        case releaseGroup = "release_group"
        case versionLabel = "version_label"
        case versionCount = "version_count"
        case durationMS = "duration_ms"
        case videoCodec = "video_codec"
        case videoWidth = "video_width"
        case videoHeight = "video_height"
        case videoHDR = "video_hdr"
        case audioCodec = "audio_codec"
        case audioChannels = "audio_channels"
        case audioLanguages = "audio_languages"
        case dualAudio = "dual_audio"
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case ratingVotes = "rating_votes"
        case externalRatings = "external_ratings"
        case contentRating = "content_rating"
        case createdAt = "created_at"
    }
}

public typealias MediaItemDTO = MediaItemSummaryDTO

public struct MediaVersionDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let edition: String?
    public let versionLabel: String
    public let container: String?
    public let videoCodec: String?
    public let videoWidth: Int?
    public let videoHeight: Int?
    public let videoHDR: String?
    public let audioCodec: String?
    public let audioChannels: Int?
    public let bitrate: Int64?
    public let fileSize: Int64?
    public let durationMS: Int64?

    public init(
        id: String,
        edition: String? = nil,
        versionLabel: String = "",
        container: String? = nil,
        videoCodec: String? = nil,
        videoWidth: Int? = nil,
        videoHeight: Int? = nil,
        videoHDR: String? = nil,
        audioCodec: String? = nil,
        audioChannels: Int? = nil,
        bitrate: Int64? = nil,
        fileSize: Int64? = nil,
        durationMS: Int64? = nil
    ) {
        self.id = id
        self.edition = edition
        self.versionLabel = versionLabel
        self.container = container
        self.videoCodec = videoCodec
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.videoHDR = videoHDR
        self.audioCodec = audioCodec
        self.audioChannels = audioChannels
        self.bitrate = bitrate
        self.fileSize = fileSize
        self.durationMS = durationMS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        edition = try c.decodeIfPresent(String.self, forKey: .edition)
        versionLabel = try c.decodeIfPresent(String.self, forKey: .versionLabel) ?? ""
        container = try c.decodeIfPresent(String.self, forKey: .container)
        videoCodec = try c.decodeIfPresent(String.self, forKey: .videoCodec)
        videoWidth = try c.decodeIfPresent(Int.self, forKey: .videoWidth)
        videoHeight = try c.decodeIfPresent(Int.self, forKey: .videoHeight)
        videoHDR = try c.decodeIfPresent(String.self, forKey: .videoHDR)
        audioCodec = try c.decodeIfPresent(String.self, forKey: .audioCodec)
        audioChannels = try c.decodeIfPresent(Int.self, forKey: .audioChannels)
        bitrate = try c.decodeIfPresent(Int64.self, forKey: .bitrate)
        fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize)
        durationMS = try c.decodeIfPresent(Int64.self, forKey: .durationMS)
    }

    enum CodingKeys: String, CodingKey {
        case id, edition, container, bitrate
        case versionLabel = "version_label"
        case videoCodec = "video_codec"
        case videoWidth = "video_width"
        case videoHeight = "video_height"
        case videoHDR = "video_hdr"
        case audioCodec = "audio_codec"
        case audioChannels = "audio_channels"
        case fileSize = "file_size"
        case durationMS = "duration_ms"
    }
}

public struct CreditPersonDTO: Codable, Sendable, Hashable {
    public let name: String
    public let role: String?
    public let department: String?
    public let photoURL: String?

    public init(name: String, role: String? = nil, department: String? = nil, photoURL: String? = nil) {
        self.name = name
        self.role = role
        self.department = department
        self.photoURL = photoURL
    }

    enum CodingKeys: String, CodingKey {
        case name, role, department
        case photoURL = "photo_url"
    }
}

public struct ChapterInfo: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { index }
    public let index: Int
    public let title: String?
    public let startMS: Int64
    public let endMS: Int64
    public let kind: String
    public let thumbnailURL: String?

    public init(
        index: Int,
        title: String? = nil,
        startMS: Int64,
        endMS: Int64,
        kind: String,
        thumbnailURL: String? = nil
    ) {
        self.index = index
        self.title = title
        self.startMS = startMS
        self.endMS = endMS
        self.kind = kind
        self.thumbnailURL = thumbnailURL
    }

    public var isSkippable: Bool {
        switch kind {
        case "intro", "outro", "recap", "preview":
            return true
        default:
            return false
        }
    }

    public var skipLabel: String {
        switch kind {
        case "intro": return "Skip Intro"
        case "outro": return "Skip Credits"
        case "recap": return "Skip Recap"
        case "preview": return "Skip Preview"
        default: return "Skip"
        }
    }

    enum CodingKeys: String, CodingKey {
        case index, title, kind
        case startMS = "start_ms"
        case endMS = "end_ms"
        case thumbnailURL = "thumbnail_url"
    }
}

public struct StreamInfo: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { index }
    public let index: Int
    public let type: String
    public let codec: String
    public let profile: String?
    public let pixFmt: String?
    public let codecTag: String?
    public let colorSpace: String?
    public let colorTransfer: String?
    public let colorPrimaries: String?
    public let dvProfile: Int?
    public let dvCompatID: Int?
    public let language: String?
    public let title: String?
    public let width: Int?
    public let height: Int?
    public let hdr: String?
    public let channels: Int?
    public let channelLayout: String?
    public let isDefault: Bool?
    public let forced: Bool?

    enum CodingKeys: String, CodingKey {
        case index, type, codec, profile, language, title, width, height, hdr, channels, forced
        case pixFmt = "pix_fmt"
        case codecTag = "codec_tag"
        case colorSpace = "color_space"
        case colorTransfer = "color_transfer"
        case colorPrimaries = "color_primaries"
        case dvProfile = "dv_profile"
        case dvCompatID = "dv_compat_id"
        case channelLayout = "channel_layout"
        case isDefault = "default"
    }
}

public struct MediaItemDetailDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let libraryID: String
    public let kind: String
    public let title: String
    public let originalTitle: String?
    public let year: Int?
    public let seriesTitle: String?
    public let seasonNumber: Int?
    public let episodeNumber: Int?
    public let absoluteEpisodeNumber: Int?
    public let releaseGroup: String?
    public let edition: String?
    public let versionLabel: String?
    public let versionCount: Int?
    public let container: String?
    public let durationMS: Int64
    public let videoCodec: String?
    public let videoWidth: Int?
    public let videoHeight: Int?
    public let videoHDR: String?
    public let audioCodec: String?
    public let audioChannels: Int?
    public let audioLanguages: [String]?
    public let dualAudio: Bool?
    public let posterURL: String?
    public let backdropURL: String?
    public let overview: String?
    public let rating: Double?
    /// TMDB vote count behind `rating`; `nil` when unknown (or from servers that predate it).
    public let ratingVotes: Int?
    public let externalRatings: ExternalRatingsDTO?
    public let contentRating: String?
    public let createdAt: Date

    public let tagline: String?
    public let releaseDate: String?
    public let genres: [String]
    public let directors: [String]
    public let writers: [String]
    public let studios: [String]
    public let cast: [CreditPersonDTO]
    public let tmdbID: String?
    public let imdbID: String?
    public let filePath: String?
    public let fileSize: Int64
    public let bitrate: Int64
    public let streams: [StreamInfo]
    public let chapters: [ChapterInfo]
    public let audioTracks: [AudioTrackDTO]
    public let subtitles: [SubtitleStreamDTO]
    public let selectedAudioIndex: Int?
    public let selectedSubtitleIndex: Int?
    public let progress: ProgressDTO?
    public let inWatchlist: Bool
    public let isFavorite: Bool
    public let versions: [MediaVersionDTO]
    public let collections: [CollectionSummaryDTO]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        libraryID = try c.decode(String.self, forKey: .libraryID)
        kind = try c.decode(String.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        originalTitle = try c.decodeIfPresent(String.self, forKey: .originalTitle)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        seriesTitle = try c.decodeIfPresent(String.self, forKey: .seriesTitle)
        seasonNumber = try c.decodeIfPresent(Int.self, forKey: .seasonNumber)
        episodeNumber = try c.decodeIfPresent(Int.self, forKey: .episodeNumber)
        absoluteEpisodeNumber = try c.decodeIfPresent(Int.self, forKey: .absoluteEpisodeNumber)
        releaseGroup = try c.decodeIfPresent(String.self, forKey: .releaseGroup)
        edition = try c.decodeIfPresent(String.self, forKey: .edition)
        versionLabel = try c.decodeIfPresent(String.self, forKey: .versionLabel)
        versionCount = try c.decodeIfPresent(Int.self, forKey: .versionCount)
        container = try c.decodeIfPresent(String.self, forKey: .container)
        durationMS = try c.decode(Int64.self, forKey: .durationMS)
        videoCodec = try c.decodeIfPresent(String.self, forKey: .videoCodec)
        videoWidth = try c.decodeIfPresent(Int.self, forKey: .videoWidth)
        videoHeight = try c.decodeIfPresent(Int.self, forKey: .videoHeight)
        videoHDR = try c.decodeIfPresent(String.self, forKey: .videoHDR)
        audioCodec = try c.decodeIfPresent(String.self, forKey: .audioCodec)
        audioChannels = try c.decodeIfPresent(Int.self, forKey: .audioChannels)
        audioLanguages = try c.decodeIfPresent([String].self, forKey: .audioLanguages)
        dualAudio = try c.decodeIfPresent(Bool.self, forKey: .dualAudio)
        posterURL = try c.decodeIfPresent(String.self, forKey: .posterURL)
        backdropURL = try c.decodeIfPresent(String.self, forKey: .backdropURL)
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        rating = try c.decodeIfPresent(Double.self, forKey: .rating)
        ratingVotes = try c.decodeIfPresent(Int.self, forKey: .ratingVotes)
        externalRatings = try c.decodeIfPresent(ExternalRatingsDTO.self, forKey: .externalRatings)
        contentRating = try c.decodeIfPresent(String.self, forKey: .contentRating)
        createdAt = try c.decode(Date.self, forKey: .createdAt)

        tagline = try c.decodeIfPresent(String.self, forKey: .tagline)
        releaseDate = try c.decodeIfPresent(String.self, forKey: .releaseDate)
        genres = try c.decodeIfPresent([String].self, forKey: .genres) ?? []
        directors = try c.decodeIfPresent([String].self, forKey: .directors) ?? []
        writers = try c.decodeIfPresent([String].self, forKey: .writers) ?? []
        studios = try c.decodeIfPresent([String].self, forKey: .studios) ?? []
        cast = try c.decodeIfPresent([CreditPersonDTO].self, forKey: .cast) ?? []
        tmdbID = try c.decodeIfPresent(String.self, forKey: .tmdbID)
        imdbID = try c.decodeIfPresent(String.self, forKey: .imdbID)
        filePath = try c.decodeIfPresent(String.self, forKey: .filePath)
        fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        bitrate = try c.decodeIfPresent(Int64.self, forKey: .bitrate) ?? 0
        streams = try c.decodeIfPresent([StreamInfo].self, forKey: .streams) ?? []
        chapters = try c.decodeIfPresent([ChapterInfo].self, forKey: .chapters) ?? []
        audioTracks = try c.decodeIfPresent([AudioTrackDTO].self, forKey: .audioTracks) ?? []
        subtitles = try c.decodeIfPresent([SubtitleStreamDTO].self, forKey: .subtitles) ?? []
        selectedAudioIndex = try c.decodeIfPresent(Int.self, forKey: .selectedAudioIndex)
        selectedSubtitleIndex = try c.decodeIfPresent(Int.self, forKey: .selectedSubtitleIndex)
        progress = try c.decodeIfPresent(ProgressDTO.self, forKey: .progress)
        inWatchlist = try c.decodeIfPresent(Bool.self, forKey: .inWatchlist) ?? false
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        versions = try c.decodeIfPresent([MediaVersionDTO].self, forKey: .versions) ?? []
        collections = try c.decodeIfPresent([CollectionSummaryDTO].self, forKey: .collections) ?? []
    }

    public var summary: MediaItemSummaryDTO {
        MediaItemSummaryDTO(
            id: id,
            libraryID: libraryID,
            kind: kind,
            title: title,
            originalTitle: originalTitle,
            year: year,
            seriesTitle: seriesTitle,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            absoluteEpisodeNumber: absoluteEpisodeNumber,
            releaseGroup: releaseGroup,
            edition: edition,
            versionLabel: versionLabel,
            versionCount: versionCount,
            container: container,
            durationMS: durationMS,
            videoCodec: videoCodec,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            videoHDR: videoHDR,
            audioCodec: audioCodec,
            audioChannels: audioChannels,
            audioLanguages: audioLanguages,
            dualAudio: dualAudio,
            posterURL: posterURL,
            backdropURL: backdropURL,
            overview: overview,
            rating: rating,
            ratingVotes: ratingVotes,
            externalRatings: externalRatings,
            contentRating: contentRating,
            genres: genres,
            createdAt: createdAt
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, year, edition, container, overview, rating, genres
        case tagline, directors, writers, studios, cast, bitrate, streams, chapters, subtitles, progress
        case versions, collections
        case libraryID = "library_id"
        case originalTitle = "original_title"
        case seriesTitle = "series_title"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case absoluteEpisodeNumber = "absolute_episode_number"
        case releaseGroup = "release_group"
        case versionLabel = "version_label"
        case versionCount = "version_count"
        case durationMS = "duration_ms"
        case videoCodec = "video_codec"
        case videoWidth = "video_width"
        case videoHeight = "video_height"
        case videoHDR = "video_hdr"
        case audioCodec = "audio_codec"
        case audioChannels = "audio_channels"
        case audioLanguages = "audio_languages"
        case dualAudio = "dual_audio"
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case ratingVotes = "rating_votes"
        case externalRatings = "external_ratings"
        case contentRating = "content_rating"
        case createdAt = "created_at"
        case releaseDate = "release_date"
        case tmdbID = "tmdb_id"
        case imdbID = "imdb_id"
        case filePath = "file_path"
        case fileSize = "file_size"
        case audioTracks = "audio_tracks"
        case selectedAudioIndex = "selected_audio_index"
        case selectedSubtitleIndex = "selected_subtitle_index"
        case inWatchlist = "in_watchlist"
        case isFavorite = "is_favorite"
    }
}

public struct ListItemsResponse: Codable, Sendable, Hashable {
    public let items: [MediaItemSummaryDTO]
    public let total: Int
    public let limit: Int
    public let offset: Int
    /// With `letters=true` and a title sort. nil from servers up to v0.10.2.
    public let letters: [TitleLetterDTO]?

    public init(items: [MediaItemSummaryDTO], total: Int, limit: Int, offset: Int, letters: [TitleLetterDTO]? = nil) {
        self.items = items
        self.total = total
        self.limit = limit
        self.offset = offset
        self.letters = letters
    }
}

/// Where one first letter starts in a whole title-sorted list, filters included.
public struct TitleLetterDTO: Codable, Sendable, Hashable {
    /// `A` to `Z`, `#` for digits and symbols (before A), or `other` for accents and other scripts (after Z).
    public let letter: String
    public let offset: Int
    public let count: Int

    public init(letter: String, offset: Int, count: Int) {
        self.letter = letter
        self.offset = offset
        self.count = count
    }
}

public struct SimilarItemsResponse: Codable, Sendable, Hashable {
    public let items: [MediaItemSummaryDTO]
    public let series: [SeriesSummaryDTO]

    public init(items: [MediaItemSummaryDTO] = [], series: [SeriesSummaryDTO] = []) {
        self.items = items
        self.series = series
    }
}

public struct UserMarkResponse: Codable, Sendable, Hashable {
    public let itemID: String
    public let inWatchlist: Bool?
    public let isFavorite: Bool?

    public init(itemID: String, inWatchlist: Bool? = nil, isFavorite: Bool? = nil) {
        self.itemID = itemID
        self.inWatchlist = inWatchlist
        self.isFavorite = isFavorite
    }

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case inWatchlist = "in_watchlist"
        case isFavorite = "is_favorite"
    }
}

public struct DirectLinkDTO: Codable, Sendable, Hashable {
    public let streamURL: String
    public let downloadURL: String
    public let filename: String
    public let expiresAt: Date

    public init(streamURL: String, downloadURL: String, filename: String, expiresAt: Date) {
        self.streamURL = streamURL
        self.downloadURL = downloadURL
        self.filename = filename
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case streamURL = "stream_url"
        case downloadURL = "download_url"
        case filename
        case expiresAt = "expires_at"
    }
}

public struct MediaListQuery: Sendable, Hashable {
    public var libraryID: String?
    public var kind: String?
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
    /// Servers up to v0.10.2 don't know these three and answer as if they weren't there.
    public var favorite: Bool?
    public var standalone: Bool?
    public var letters: Bool?
    public var sort: String?
    public var limit: Int?
    public var offset: Int?

    public init(
        libraryID: String? = nil,
        kind: String? = nil,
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
        standalone: Bool? = nil,
        letters: Bool? = nil,
        sort: String? = nil,
        limit: Int? = nil,
        offset: Int? = nil
    ) {
        self.libraryID = libraryID
        self.kind = kind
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
        self.standalone = standalone
        self.letters = letters
        self.sort = sort
        self.limit = limit
        self.offset = offset
    }

    public func queryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let libraryID, !libraryID.isEmpty { items.append(.init(name: "library_id", value: libraryID)) }
        if let kind, !kind.isEmpty { items.append(.init(name: "kind", value: kind)) }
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
        if let standalone, standalone { items.append(.init(name: "standalone", value: "true")) }
        if let letters, letters { items.append(.init(name: "letters", value: "true")) }
        if let sort, !sort.isEmpty { items.append(.init(name: "sort", value: sort)) }
        if let limit { items.append(.init(name: "limit", value: String(limit))) }
        if let offset, offset > 0 { items.append(.init(name: "offset", value: String(offset))) }
        return items
    }
}
