import Foundation

public enum PosterBadge: String, Codable, Sendable, Hashable, CaseIterable {
    case resolution
    case hdr
    case dualAudio = "dual_audio"
    case seasons
    case rating
}

/// Anime-library audio/subtitle choice (`anime_audio`). The server applies it to anime items only,
/// in place of `audio_language` / `subtitles_enabled`, which stay the defaults for other media.
public enum AnimeAudioMode: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Older automatic rules. Sent as "auto" to clear a stored choice; the server then omits it.
    case auto
    /// Japanese audio with full subtitles.
    case subbed
    /// Audio in the viewer's language with Signs & Songs only.
    case dubbed

    public var id: String { rawValue }

    /// Parses a server value; nil for missing or unknown values.
    public init?(serverValue: String?) {
        guard let raw = serverValue?.trimmingCharacters(in: .whitespaces).lowercased(),
              let mode = AnimeAudioMode(rawValue: raw) else { return nil }
        self = mode
    }

    public var displayName: String {
        switch self {
        case .auto: return "Automatic"
        case .subbed: return "Subbed (Japanese · Subtitles)"
        case .dubbed: return "Dubbed (Your Language · Signs/Songs)"
        }
    }
}

public struct UserPreferences: Codable, Sendable, Hashable {
    public var audioLanguage: String?
    public var subtitleLanguage: String?
    public var subtitlesEnabled: Bool
    public var autoplayNext: Bool
    public var combineNextUp: Bool
    public var posterBadges: [PosterBadge]?
    public var maxBitrate: Int64?
    /// Chapter tick marks on the scrub bar. Not used on Apple TV yet, but a preferences PATCH
    /// replaces the whole object, so it must round-trip or saving here would turn it off.
    public var showChapterMarkers: Bool
    /// Auto-skip behaviour for `PlaybackPlan.segments` (`auto_skip_intro` / `_recap` / `_credits`).
    public var autoSkipIntro: AutoSkipMode
    public var autoSkipRecap: AutoSkipMode
    public var autoSkipCredits: AutoSkipMode
    /// Synced subtitle appearance; nil until first saved (render `SubtitleStyle.default`).
    /// Encoded only when set, and the server keeps the stored value when it is omitted.
    public var subtitleStyle: SubtitleStyle?
    /// Anime Sub/Dub choice; nil when none is stored (automatic). Encoded only when set, and the
    /// server keeps the stored value when it is omitted, so set `.auto` to clear it.
    public var animeAudio: AnimeAudioMode?

    public init(
        audioLanguage: String? = nil,
        subtitleLanguage: String? = nil,
        subtitlesEnabled: Bool = false,
        autoplayNext: Bool = true,
        combineNextUp: Bool = true,
        posterBadges: [PosterBadge]? = nil,
        maxBitrate: Int64? = nil,
        showChapterMarkers: Bool = true,
        autoSkipIntro: AutoSkipMode = AutoSkipMode.defaultIntro,
        autoSkipRecap: AutoSkipMode = AutoSkipMode.defaultRecap,
        autoSkipCredits: AutoSkipMode = AutoSkipMode.defaultCredits,
        subtitleStyle: SubtitleStyle? = nil,
        animeAudio: AnimeAudioMode? = nil
    ) {
        self.audioLanguage = audioLanguage
        self.subtitleLanguage = subtitleLanguage
        self.subtitlesEnabled = subtitlesEnabled
        self.autoplayNext = autoplayNext
        self.combineNextUp = combineNextUp
        self.posterBadges = posterBadges
        self.maxBitrate = maxBitrate
        self.showChapterMarkers = showChapterMarkers
        self.autoSkipIntro = autoSkipIntro
        self.autoSkipRecap = autoSkipRecap
        self.autoSkipCredits = autoSkipCredits
        self.subtitleStyle = subtitleStyle
        self.animeAudio = animeAudio
    }

    /// The style to render: the stored one, or the default look.
    public var effectiveSubtitleStyle: SubtitleStyle {
        subtitleStyle ?? .default
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.audioLanguage = try container.decodeIfPresent(String.self, forKey: .audioLanguage)
        self.subtitleLanguage = try container.decodeIfPresent(String.self, forKey: .subtitleLanguage)
        self.subtitlesEnabled = try container.decodeIfPresent(Bool.self, forKey: .subtitlesEnabled) ?? false
        self.autoplayNext = try container.decodeIfPresent(Bool.self, forKey: .autoplayNext) ?? true
        self.combineNextUp = try container.decodeIfPresent(Bool.self, forKey: .combineNextUp) ?? true
        self.posterBadges = try container.decodeIfPresent([PosterBadge].self, forKey: .posterBadges)
        self.maxBitrate = try container.decodeIfPresent(Int64.self, forKey: .maxBitrate)
        self.showChapterMarkers = try container.decodeIfPresent(Bool.self, forKey: .showChapterMarkers) ?? true
        self.autoSkipIntro = AutoSkipMode(serverValue: try container.decodeIfPresent(String.self, forKey: .autoSkipIntro)) ?? .defaultIntro
        self.autoSkipRecap = AutoSkipMode(serverValue: try container.decodeIfPresent(String.self, forKey: .autoSkipRecap)) ?? .defaultRecap
        self.autoSkipCredits = AutoSkipMode(serverValue: try container.decodeIfPresent(String.self, forKey: .autoSkipCredits)) ?? .defaultCredits
        self.subtitleStyle = try container.decodeIfPresent(SubtitleStyle.self, forKey: .subtitleStyle)
        self.animeAudio = AnimeAudioMode(serverValue: try container.decodeIfPresent(String.self, forKey: .animeAudio))
    }

    enum CodingKeys: String, CodingKey {
        case audioLanguage = "audio_language"
        case subtitleLanguage = "subtitle_language"
        case subtitlesEnabled = "subtitles_enabled"
        case autoplayNext = "autoplay_next"
        case combineNextUp = "combine_next_up"
        case posterBadges = "poster_badges"
        case maxBitrate = "max_bitrate"
        case showChapterMarkers = "show_chapter_markers"
        case autoSkipIntro = "auto_skip_intro"
        case autoSkipRecap = "auto_skip_recap"
        case autoSkipCredits = "auto_skip_credits"
        case subtitleStyle = "subtitle_style"
        case animeAudio = "anime_audio"
    }
}

public struct UserDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String
    public let role: String
    public let avatarURL: String?
    public let allLibraries: Bool
    public let canRequest: Bool
    public let autoApproveRequests: Bool
    public let totpEnabled: Bool
    public let totpRequired: Bool
    public let preferences: UserPreferences

    public init(
        id: String,
        username: String,
        displayName: String,
        role: String,
        avatarURL: String? = nil,
        allLibraries: Bool,
        canRequest: Bool,
        autoApproveRequests: Bool,
        totpEnabled: Bool,
        totpRequired: Bool,
        preferences: UserPreferences
    ) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.role = role
        self.avatarURL = avatarURL
        self.allLibraries = allLibraries
        self.canRequest = canRequest
        self.autoApproveRequests = autoApproveRequests
        self.totpEnabled = totpEnabled
        self.totpRequired = totpRequired
        self.preferences = preferences
    }

    public var isAdmin: Bool { role == "admin" }
    public var needsTOTPEnrollment: Bool { totpRequired && !totpEnabled }

    enum CodingKeys: String, CodingKey {
        case id, username, role, preferences
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case allLibraries = "all_libraries"
        case canRequest = "can_request"
        case autoApproveRequests = "auto_approve_requests"
        case totpEnabled = "totp_enabled"
        case totpRequired = "totp_required"
    }
}

public struct UserProfileDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String
    public let role: String
    public let avatarURL: String?
    public let allLibraries: Bool
    public let canRequest: Bool
    public let autoApproveRequests: Bool
    public let totpEnabled: Bool
    public let totpRequired: Bool
    public let libraryIDs: [String]
    public let preferences: UserPreferences
    public let activeSessions: Int
    public let lastLoginAt: Date?
    public let createdAt: Date
    public let updatedAt: Date

    public var asUserDTO: UserDTO {
        UserDTO(
            id: id,
            username: username,
            displayName: displayName,
            role: role,
            avatarURL: avatarURL,
            allLibraries: allLibraries,
            canRequest: canRequest,
            autoApproveRequests: autoApproveRequests,
            totpEnabled: totpEnabled,
            totpRequired: totpRequired,
            preferences: preferences
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, username, role, preferences
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case allLibraries = "all_libraries"
        case canRequest = "can_request"
        case autoApproveRequests = "auto_approve_requests"
        case totpEnabled = "totp_enabled"
        case totpRequired = "totp_required"
        case libraryIDs = "library_ids"
        case activeSessions = "active_sessions"
        case lastLoginAt = "last_login_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct SessionDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let clientName: String
    public let clientKind: String
    public let ipAddress: String
    public let expiresAt: Date
    public let lastSeenAt: Date
    public let current: Bool

    public init(
        id: String,
        clientName: String,
        clientKind: String,
        ipAddress: String,
        expiresAt: Date,
        lastSeenAt: Date,
        current: Bool
    ) {
        self.id = id
        self.clientName = clientName
        self.clientKind = clientKind
        self.ipAddress = ipAddress
        self.expiresAt = expiresAt
        self.lastSeenAt = lastSeenAt
        self.current = current
    }

    enum CodingKeys: String, CodingKey {
        case id, current
        case clientName = "client_name"
        case clientKind = "client_kind"
        case ipAddress = "ip_address"
        case expiresAt = "expires_at"
        case lastSeenAt = "last_seen_at"
    }
}

public struct TokenResponse: Codable, Sendable, Hashable {
    public let user: UserDTO
    public let sessionID: String
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date

    public init(
        user: UserDTO,
        sessionID: String,
        accessToken: String,
        refreshToken: String,
        expiresAt: Date
    ) {
        self.user = user
        self.sessionID = sessionID
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case user
        case sessionID = "session_id"
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresAt = "expires_at"
    }
}

public struct MeResponse: Codable, Sendable, Hashable {
    public let user: UserDTO
    public let session: SessionDTO

    public init(user: UserDTO, session: SessionDTO) {
        self.user = user
        self.session = session
    }
}

public struct DeviceStartResponse: Codable, Sendable, Hashable {
    public let deviceCode: String
    public let userCode: String
    public let expiresIn: Int
    public let interval: Int

    public init(deviceCode: String, userCode: String, expiresIn: Int, interval: Int) {
        self.deviceCode = deviceCode
        self.userCode = userCode
        self.expiresIn = expiresIn
        self.interval = interval
    }

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
        case userCode = "user_code"
        case expiresIn = "expires_in"
        case interval
    }
}

public struct LogoutResponse: Codable, Sendable, Hashable {
    public let revoked: Bool
}

public struct SessionsResponse: Codable, Sendable, Hashable {
    public let sessions: [SessionDTO]
}

public struct RevokeSessionsResponse: Codable, Sendable, Hashable {
    public let revokedCount: Int64

    enum CodingKeys: String, CodingKey {
        case revokedCount = "revoked_count"
    }
}

public struct LoginRequest: Codable, Sendable, Hashable {
    public let username: String
    public let password: String
    public let totpCode: String?
    public let clientKind: String
    public let clientName: String?

    public init(
        username: String,
        password: String,
        totpCode: String? = nil,
        clientKind: String = "app",
        clientName: String? = nil
    ) {
        self.username = username
        self.password = password
        self.totpCode = totpCode
        self.clientKind = clientKind
        self.clientName = clientName
    }

    enum CodingKeys: String, CodingKey {
        case username, password
        case totpCode = "totp_code"
        case clientKind = "client_kind"
        case clientName = "client_name"
    }
}

public struct RefreshRequest: Codable, Sendable, Hashable {
    public let refreshToken: String

    public init(refreshToken: String) {
        self.refreshToken = refreshToken
    }

    enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
    }
}

public struct DeviceStartRequest: Codable, Sendable, Hashable {
    public let clientName: String?

    public init(clientName: String? = nil) {
        self.clientName = clientName
    }

    enum CodingKeys: String, CodingKey {
        case clientName = "client_name"
    }
}

public struct DeviceTokenRequest: Codable, Sendable, Hashable {
    public let deviceCode: String

    public init(deviceCode: String) {
        self.deviceCode = deviceCode
    }

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
    }
}

public struct UpdateProfileRequest: Codable, Sendable, Hashable {
    public var displayName: String?
    public var preferences: UserPreferences?

    public init(displayName: String? = nil, preferences: UserPreferences? = nil) {
        self.displayName = displayName
        self.preferences = preferences
    }

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case preferences
    }
}
