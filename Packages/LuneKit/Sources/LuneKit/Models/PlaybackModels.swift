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

    public init(
        index: Int,
        codec: String,
        language: String? = nil,
        title: String? = nil,
        channels: Int? = nil,
        channelLayout: String? = nil,
        isDefault: Bool? = nil
    ) {
        self.index = index
        self.codec = codec
        self.language = language
        self.title = title
        self.channels = channels
        self.channelLayout = channelLayout
        self.isDefault = isDefault
    }

    enum CodingKeys: String, CodingKey {
        case index, codec, language, title, channels
        case channelLayout = "channel_layout"
        case isDefault = "default"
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
        case mode, reason, subtitles, chapters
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

    public init(item: MediaItemSummaryDTO, lastPlayedAt: Date) {
        self.item = item
        self.lastPlayedAt = lastPlayedAt
    }

    enum CodingKeys: String, CodingKey {
        case item
        case lastPlayedAt = "last_played_at"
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
    public let isNextUp: Bool

    public init(item: MediaItemSummaryDTO, progress: ProgressDTO?, lastPlayedAt: Date, isNextUp: Bool) {
        self.item = item
        self.progress = progress
        self.lastPlayedAt = lastPlayedAt
        self.isNextUp = isNextUp
    }
}
