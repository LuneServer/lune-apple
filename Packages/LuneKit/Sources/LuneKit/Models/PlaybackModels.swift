import Foundation

public struct ClientCapabilities: Codable, Sendable, Hashable {
    public var containers: [String]
    public var videoCodecs: [String]
    public var audioCodecs: [String]
    public var supports10BitH264: Bool?
    public var supports10BitHEVC: Bool?
    public var supportsHDR: Bool?
    public var supportsDoVi: Bool?
    public var maxAudioChannels: Int?
    public var maxBitrate: Int64?
    public var maxWidth: Int?
    public var maxHeight: Int?
    public var audioStreamIndex: Int?
    public var supportsClientAudioSelection: Bool?
    public var burnSubtitleStreamIndex: Int?
    public var startPositionMS: Int64?
    public var forceTranscode: Bool?
    public var clientName: String?

    public init(
        containers: [String] = ["mp4", "m4v", "mov"],
        videoCodecs: [String] = ["h264", "hevc"],
        audioCodecs: [String] = ["aac", "ac3", "eac3", "flac", "mp3"],
        supports10BitH264: Bool? = false,
        supports10BitHEVC: Bool? = true,
        supportsHDR: Bool? = nil,
        supportsDoVi: Bool? = nil,
        maxAudioChannels: Int? = nil,
        maxBitrate: Int64? = nil,
        maxWidth: Int? = nil,
        maxHeight: Int? = nil,
        audioStreamIndex: Int? = nil,
        supportsClientAudioSelection: Bool? = nil,
        burnSubtitleStreamIndex: Int? = nil,
        startPositionMS: Int64? = nil,
        forceTranscode: Bool? = nil,
        clientName: String? = nil
    ) {
        self.containers = containers
        self.videoCodecs = videoCodecs
        self.audioCodecs = audioCodecs
        self.supports10BitH264 = supports10BitH264
        self.supports10BitHEVC = supports10BitHEVC
        self.supportsHDR = supportsHDR
        self.supportsDoVi = supportsDoVi
        self.maxAudioChannels = maxAudioChannels
        self.maxBitrate = maxBitrate
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.audioStreamIndex = audioStreamIndex
        self.supportsClientAudioSelection = supportsClientAudioSelection
        self.burnSubtitleStreamIndex = burnSubtitleStreamIndex
        self.startPositionMS = startPositionMS
        self.forceTranscode = forceTranscode
        self.clientName = clientName
    }

    enum CodingKeys: String, CodingKey {
        case containers
        case videoCodecs = "video_codecs"
        case audioCodecs = "audio_codecs"
        case supports10BitH264 = "supports_10bit_h264"
        case supports10BitHEVC = "supports_10bit_hevc"
        case supportsHDR = "supports_hdr"
        case supportsDoVi = "supports_dovi"
        case maxAudioChannels = "max_audio_channels"
        case maxBitrate = "max_bitrate"
        case maxWidth = "max_width"
        case maxHeight = "max_height"
        case audioStreamIndex = "audio_stream_index"
        case supportsClientAudioSelection = "supports_client_audio_selection"
        case burnSubtitleStreamIndex = "burn_subtitle_stream_index"
        case startPositionMS = "start_position_ms"
        case forceTranscode = "force_transcode"
        case clientName = "client_name"
    }
}

public struct AudioTrackDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { index }
    public let index: Int
    public let codec: String
    public let language: String?
    public let title: String?
    public let channels: Int?
    public let channelLayout: String?
    public let isDefault: Bool?
    public let isAtmos: Bool?

    public init(
        index: Int,
        codec: String,
        language: String? = nil,
        title: String? = nil,
        channels: Int? = nil,
        channelLayout: String? = nil,
        isDefault: Bool? = nil,
        isAtmos: Bool? = nil
    ) {
        self.index = index
        self.codec = codec
        self.language = language
        self.title = title
        self.channels = channels
        self.channelLayout = channelLayout
        self.isDefault = isDefault
        self.isAtmos = isAtmos
    }

    enum CodingKeys: String, CodingKey {
        case index, codec, language, title, channels
        case channelLayout = "channel_layout"
        case isDefault = "default"
        case isAtmos = "is_atmos"
    }
}

public struct SubtitleStreamDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { index }
    public let index: Int
    public let language: String
    public let label: String
    public let format: String?
    public let source: String?
    public let forced: Bool?
    public let requiresBurnIn: Bool?
    public let streamIndex: Int?
    public let url: String

    public init(
        index: Int,
        language: String,
        label: String,
        format: String? = nil,
        source: String? = nil,
        forced: Bool? = nil,
        requiresBurnIn: Bool? = nil,
        streamIndex: Int? = nil,
        url: String
    ) {
        self.index = index
        self.language = language
        self.label = label
        self.format = format
        self.source = source
        self.forced = forced
        self.requiresBurnIn = requiresBurnIn
        self.streamIndex = streamIndex
        self.url = url
    }

    enum CodingKeys: String, CodingKey {
        case index, language, label, format, source, forced, url
        case requiresBurnIn = "requires_burn_in"
        case streamIndex = "stream_index"
    }
}

public struct PlaybackPlan: Codable, Sendable, Hashable {
    public let sessionID: String
    public let itemID: String
    public let mode: String
    public let reason: String
    public let videoCopy: Bool
    public let audioCopy: Bool
    public let hwAccel: String?
    public let streamURL: String
    public let mimeType: String
    public let audioTracks: [AudioTrackDTO]
    public let subtitles: [SubtitleStreamDTO]
    public let selectedAudioIndex: Int?
    public let selectedSubtitleIndex: Int?
    public let burnSubtitleStreamIndex: Int?
    public let chapters: [ChapterInfo]
    /// Scrubbing-preview sprite sheets, present once the server's maintenance job built them.
    public let trickplay: TrickplayInfo?
    /// Skippable spans (chapter markers + TheIntroDB / IntroDB). Older servers omit it, so it falls back to
    /// the skippable chapters.
    public let segments: [SkipSegment]
    public let transcodeEnabled: Bool
    public let resumePositionMS: Int64
    public let durationMS: Int64
    public let expiresAt: Date

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        itemID = try c.decode(String.self, forKey: .itemID)
        mode = try c.decode(String.self, forKey: .mode)
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        videoCopy = try c.decodeIfPresent(Bool.self, forKey: .videoCopy) ?? false
        audioCopy = try c.decodeIfPresent(Bool.self, forKey: .audioCopy) ?? false
        hwAccel = try c.decodeIfPresent(String.self, forKey: .hwAccel)
        streamURL = try c.decode(String.self, forKey: .streamURL)
        mimeType = try c.decodeIfPresent(String.self, forKey: .mimeType) ?? ""
        audioTracks = try c.decodeIfPresent([AudioTrackDTO].self, forKey: .audioTracks) ?? []
        subtitles = try c.decodeIfPresent([SubtitleStreamDTO].self, forKey: .subtitles) ?? []
        selectedAudioIndex = try c.decodeIfPresent(Int.self, forKey: .selectedAudioIndex)
        selectedSubtitleIndex = try c.decodeIfPresent(Int.self, forKey: .selectedSubtitleIndex)
        burnSubtitleStreamIndex = try c.decodeIfPresent(Int.self, forKey: .burnSubtitleStreamIndex)
        chapters = try c.decodeIfPresent([ChapterInfo].self, forKey: .chapters) ?? []
        trickplay = try c.decodeIfPresent(TrickplayInfo.self, forKey: .trickplay)
        if let decoded = try c.decodeIfPresent([SkipSegment].self, forKey: .segments) {
            segments = decoded.filter(\.isSkippable)
        } else {
            segments = SkipSegment.fromChapters(chapters)
        }
        transcodeEnabled = try c.decodeIfPresent(Bool.self, forKey: .transcodeEnabled) ?? false
        resumePositionMS = try c.decodeIfPresent(Int64.self, forKey: .resumePositionMS) ?? 0
        durationMS = try c.decodeIfPresent(Int64.self, forKey: .durationMS) ?? 0
        expiresAt = try c.decode(Date.self, forKey: .expiresAt)
    }

    public var modeLabel: String {
        switch mode {
        case "direct":
            return "Direct Play"
        case "remux":
            return audioCopy ? "Direct Stream" : "Direct Stream · Audio Transcode"
        default:
            return "Transcode"
        }
    }

    enum CodingKeys: String, CodingKey {
        case mode, reason, subtitles, chapters, trickplay, segments
        case sessionID = "session_id"
        case itemID = "item_id"
        case videoCopy = "video_copy"
        case audioCopy = "audio_copy"
        case hwAccel = "hw_accel"
        case streamURL = "stream_url"
        case mimeType = "mime_type"
        case audioTracks = "audio_tracks"
        case selectedAudioIndex = "selected_audio_index"
        case selectedSubtitleIndex = "selected_subtitle_index"
        case burnSubtitleStreamIndex = "burn_subtitle_stream_index"
        case transcodeEnabled = "transcode_enabled"
        case resumePositionMS = "resume_position_ms"
        case durationMS = "duration_ms"
        case expiresAt = "expires_at"
    }
}

/// Mirrors `metadata.TrickplayInfo` in `lune`: a grid of `columns` × `rows` thumbnails per
/// sheet, `thumb_count` in total, one every `interval_ms` (or at `timestamps_ms` when the
/// sheets were built from keyframes only). Sheet URLs are server-relative and need Bearer auth.
public struct TrickplayInfo: Codable, Sendable, Hashable {
    public let format: String
    public let timestampsMS: [Int64]?
    public let intervalMS: Int64
    public let thumbWidth: Int
    public let thumbHeight: Int
    public let columns: Int
    public let rows: Int
    public let thumbCount: Int
    public let sheetURLs: [String]

    public init(
        format: String,
        timestampsMS: [Int64]?,
        intervalMS: Int64,
        thumbWidth: Int,
        thumbHeight: Int,
        columns: Int,
        rows: Int,
        thumbCount: Int,
        sheetURLs: [String]
    ) {
        self.format = format
        self.timestampsMS = timestampsMS
        self.intervalMS = intervalMS
        self.thumbWidth = thumbWidth
        self.thumbHeight = thumbHeight
        self.columns = columns
        self.rows = rows
        self.thumbCount = thumbCount
        self.sheetURLs = sheetURLs
    }

    /// Index of the thumbnail covering `ms`, like lune-web's `trickplayTileIndex`.
    public func tileIndex(atMS ms: Int64) -> Int {
        guard thumbCount > 0 else { return 0 }
        if let stamps = timestampsMS, stamps.count == thumbCount {
            var lo = 0
            var hi = stamps.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if stamps[mid] <= ms { lo = mid } else { hi = mid - 1 }
            }
            return lo
        }
        guard intervalMS > 0 else { return 0 }
        return min(thumbCount - 1, max(0, Int(ms / intervalMS)))
    }

    /// Sheet index and pixel rect of tile `index` inside that sheet.
    public func tileLocation(_ index: Int) -> (sheet: Int, rect: CGRect)? {
        let perSheet = columns * rows
        guard perSheet > 0, index >= 0, index < thumbCount else { return nil }
        let sheet = index / perSheet
        guard sheet < sheetURLs.count else { return nil }
        let cell = index % perSheet
        let rect = CGRect(
            x: (cell % columns) * thumbWidth,
            y: (cell / columns) * thumbHeight,
            width: thumbWidth,
            height: thumbHeight
        )
        return (sheet, rect)
    }

    enum CodingKeys: String, CodingKey {
        case format, columns, rows
        case timestampsMS = "timestamps_ms"
        case intervalMS = "interval_ms"
        case thumbWidth = "thumb_width"
        case thumbHeight = "thumb_height"
        case thumbCount = "thumb_count"
        case sheetURLs = "sheet_urls"
    }
}

public struct ProgressDTO: Codable, Sendable, Hashable {
    public let itemID: String
    public let positionMS: Int64
    public let durationMS: Int64
    public let completed: Bool
    public let playCount: Int
    public let lastPlayedAt: Date?
    public let sessionStopped: Bool?

    public init(
        itemID: String,
        positionMS: Int64,
        durationMS: Int64,
        completed: Bool,
        playCount: Int,
        lastPlayedAt: Date? = nil,
        sessionStopped: Bool? = nil
    ) {
        self.itemID = itemID
        self.positionMS = positionMS
        self.durationMS = durationMS
        self.completed = completed
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.sessionStopped = sessionStopped
    }

    public var fractionCompleted: Double {
        guard durationMS > 0 else { return completed ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(positionMS) / Double(durationMS)))
    }

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case positionMS = "position_ms"
        case durationMS = "duration_ms"
        case completed
        case playCount = "play_count"
        case lastPlayedAt = "last_played_at"
        case sessionStopped = "session_stopped"
    }
}

public struct UpdateProgressRequest: Codable, Sendable, Hashable {
    public let positionMS: Int64
    public let completed: Bool?
    public let sessionID: String?

    public init(positionMS: Int64, completed: Bool? = nil, sessionID: String? = nil) {
        self.positionMS = positionMS
        self.completed = completed
        self.sessionID = sessionID
    }

    enum CodingKeys: String, CodingKey {
        case positionMS = "position_ms"
        case completed
        case sessionID = "session_id"
    }
}

public struct ContinueWatchingItemDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: String { item.id }
    public let item: MediaItemSummaryDTO
    public let progress: ProgressDTO

    public init(item: MediaItemSummaryDTO, progress: ProgressDTO) {
        self.item = item
        self.progress = progress
    }
}

public struct ContinueWatchingResponse: Codable, Sendable, Hashable {
    public let items: [ContinueWatchingItemDTO]
}

public struct NextUpItemDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: String { item.id }
    public let item: MediaItemSummaryDTO
    public let lastPlayedAt: Date
    /// The user's last play of the series, or the next episode's added time when it arrived after
    /// that play; Next Up is sorted by it. `nil` from servers that predate it.
    public let activityAt: Date?
    /// The next episode was added after the user last watched the series.
    public let newEpisode: Bool

    /// When the series was last active for the user: `activityAt`, else `lastPlayedAt`.
    public var sortDate: Date { activityAt ?? lastPlayedAt }

    public init(item: MediaItemSummaryDTO, lastPlayedAt: Date, activityAt: Date? = nil, newEpisode: Bool = false) {
        self.item = item
        self.lastPlayedAt = lastPlayedAt
        self.activityAt = activityAt
        self.newEpisode = newEpisode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        item = try c.decode(MediaItemSummaryDTO.self, forKey: .item)
        lastPlayedAt = try c.decode(Date.self, forKey: .lastPlayedAt)
        activityAt = try c.decodeIfPresent(Date.self, forKey: .activityAt)
        newEpisode = try c.decodeIfPresent(Bool.self, forKey: .newEpisode) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case item
        case lastPlayedAt = "last_played_at"
        case activityAt = "activity_at"
        case newEpisode = "new_episode"
    }
}

public struct NextUpResponse: Codable, Sendable, Hashable {
    public let items: [NextUpItemDTO]
}

/// Unified item for combined Continue Watching + Next Up shelf when `combine_next_up == true`.
public struct HomeUpNextItem: Sendable, Hashable, Identifiable {
    public var id: String { item.id }
    public let item: MediaItemSummaryDTO
    public let progress: ProgressDTO?
    public let lastPlayedAt: Date
    /// Sort key for the merged shelf: `lastPlayedAt` for Continue Watching, `NextUpItemDTO.sortDate`
    /// for Next Up (so a newly added episode of a caught-up show comes first).
    public let activityAt: Date
    public let isNextUp: Bool

    public init(item: MediaItemSummaryDTO, progress: ProgressDTO?, lastPlayedAt: Date, activityAt: Date? = nil, isNextUp: Bool) {
        self.item = item
        self.progress = progress
        self.lastPlayedAt = lastPlayedAt
        self.activityAt = activityAt ?? lastPlayedAt
        self.isNextUp = isNextUp
    }
}
