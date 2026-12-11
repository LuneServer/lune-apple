import Foundation

public enum PosterBadge: String, Codable, Sendable, Hashable, CaseIterable {
    case resolution
    case hdr
    case dualAudio = "dual_audio"
    case seasons
    case rating
}

/// Rating providers that can be displayed on the Home hero banner and media detail pages.
public enum RatingSource: String, Codable, Sendable, Hashable, CaseIterable, Identifiable {
    case imdb
    case rtCritic = "rt_critic"
    case rtAudience = "rt_audience"
    case metacritic
    case tmdb

    public var id: String { rawValue }

    /// Default rating sources shown when the user has not customized this preference.
    public static let defaultSources: [RatingSource] = [.imdb]

    /// Fallback server availability when connected to an older server without `available_rating_sources`.
    public static let defaultAvailableSources: [RatingSource] = [.imdb, .tmdb]

    /// Sources both enabled by the user and offered by the server, in display order. When the user
    /// picked sources but the server offers none of them (e.g. only Rotten Tomatoes without an
    /// MDBList key), TMDB stands in, as it does for the server's filters (`primaryRatingSource`).
    /// An empty selection ("hide all") stays empty: no ratings. Same rule as lune-web.
    public static func active(enabled: [RatingSource], available: [RatingSource]) -> [RatingSource] {
        let availableSet = Set(available)
        let enabledSet = Set(enabled)
        let active = RatingSource.allCases.filter { availableSet.contains($0) && enabledSet.contains($0) }
        if active.isEmpty, !enabled.isEmpty, availableSet.contains(.tmdb) { return [.tmdb] }
        return active
    }

    public var displayName: String {
        switch self {
        case .imdb: return "IMDb"
        case .rtCritic: return "Rotten Tomatoes (Critics)"
        case .rtAudience: return "Rotten Tomatoes (Audience)"
        case .metacritic: return "Metacritic"
        case .tmdb: return "TMDB"
        }
    }

    public var exampleText: String {
        switch self {
        case .imdb: return "IMDb 8.4"
        case .rtCritic: return "RT 92%"
        case .rtAudience: return "Audience 88%"
        case .metacritic: return "MC 78"
        case .tmdb: return "TMDB 7.9"
        }
    }
}

extension RatingSource {
    /// A title's score from this source on a 0–10 scale, as the server's filter and sort read it.
    public func score(rating: Double?, externalRatings: ExternalRatingsDTO?) -> Double? {
        let value: Double?
        switch self {
        case .imdb: value = externalRatings?.imdb
        case .rtCritic: value = externalRatings?.rtCritic.map { Double($0) / 10 }
        case .rtAudience: value = externalRatings?.rtAudience.map { Double($0) / 10 }
        case .metacritic: value = externalRatings?.metacritic.map { Double($0) / 10 }
        case .tmdb: value = rating
        }
        guard let value, value > 0 else { return nil }
        return value
    }

    /// Fewest TMDB votes a movie, series or Discover result needs before its TMDB score stands in
    /// for selected sources that have no value. Matches the server and lune-web.
    public static let tmdbFallbackMinimumVotes = 50

    /// Fewest TMDB votes an episode needs before its TMDB score stands in as a fallback.
    public static let tmdbFallbackMinimumEpisodeVotes = 10

    /// The vote threshold for a TMDB fallback score on this kind of title.
    public static func tmdbFallbackMinimumVotes(isEpisode: Bool) -> Int {
        isEpisode ? tmdbFallbackMinimumEpisodeVotes : tmdbFallbackMinimumVotes
    }

    /// The effective rating rule shared with the server and lune-web.
    ///
    /// Returns, in the user's order, every `selected` source (already filtered to what the server
    /// offers) the title has a value for. When none of them has one, TMDB stands in (even when it
    /// is not selected) if its score exists and its vote count is unknown or at least the
    /// threshold (`tmdbFallbackMinimumVotes(isEpisode:)`); a known count below it means no rating.
    /// A selected TMDB is never a fallback, so it shows regardless of votes. An empty `selected`
    /// (the user hid every source) means no rating at all, never the TMDB fallback.
    public static func effectiveSources(
        selected: [RatingSource],
        rating: Double?,
        ratingVotes: Int?,
        externalRatings: ExternalRatingsDTO?,
        isEpisode: Bool
    ) -> [RatingSource] {
        guard !selected.isEmpty else { return [] }
        let withValue = selected.filter { $0.score(rating: rating, externalRatings: externalRatings) != nil }
        if !withValue.isEmpty { return withValue }
        guard !selected.contains(.tmdb),
              RatingSource.tmdb.score(rating: rating, externalRatings: externalRatings) != nil
        else { return [] }
        if let votes = ratingVotes, votes < tmdbFallbackMinimumVotes(isEpisode: isEpisode) {
            return []
        }
        return [.tmdb]
    }

    /// A minimum-score choice (0–10) worded in this source's own scale.
    public func minimumScoreLabel(_ minimum: Int) -> String {
        switch self {
        case .imdb: return "IMDb \(minimum).0+"
        case .rtCritic: return "RT \(minimum * 10)%+"
        case .rtAudience: return "Audience \(minimum * 10)%+"
        case .metacritic: return "Metacritic \(minimum * 10)+"
        case .tmdb: return "TMDB \(minimum).0+"
        }
    }
}

/// Cached third-party ratings returned on movies, series, Continue Watching, and Next Up DTOs.
public struct ExternalRatingsDTO: Codable, Sendable, Hashable {
    public let imdb: Double?
    public let imdbVotes: Int?
    public let rtCritic: Int?
    public let rtCriticCertified: Bool?
    public let rtAudience: Int?
    public let metacritic: Int?

    public init(
        imdb: Double? = nil,
        imdbVotes: Int? = nil,
        rtCritic: Int? = nil,
        rtCriticCertified: Bool? = nil,
        rtAudience: Int? = nil,
        metacritic: Int? = nil
    ) {
        self.imdb = imdb
        self.imdbVotes = imdbVotes
        self.rtCritic = rtCritic
        self.rtCriticCertified = rtCriticCertified
        self.rtAudience = rtAudience
        self.metacritic = metacritic
    }

    enum CodingKeys: String, CodingKey {
        case imdb
        case imdbVotes = "imdb_votes"
        case rtCritic = "rt_critic"
        case rtCriticCertified = "rt_critic_certified"
        case rtAudience = "rt_audience"
        case metacritic
    }
}

/// Anime-library audio/subtitle choice (`anime_audio`). The server applies it to anime items only,
/// in place of `audio_language` / `subtitles_enabled`, which stay the defaults for other media.
public enum AnimeAudioMode: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Japanese audio with full subtitles.
    case subbed
    /// Audio in the viewer's language with Signs & Songs only.
    case dubbed

    public var id: String { rawValue }

    /// The server's default when nothing is stored.
    public static let defaultMode: AnimeAudioMode = .subbed

    /// Parses a server value; nil for missing or unknown values (callers use `defaultMode`).
    public init?(serverValue: String?) {
        guard let raw = serverValue?.trimmingCharacters(in: .whitespaces).lowercased(),
              let mode = AnimeAudioMode(rawValue: raw) else { return nil }
        self = mode
    }

    public var displayName: String {
        switch self {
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
    /// Anime Sub/Dub choice (`anime_audio`), Subbed unless the server says otherwise.
    public var animeAudio: AnimeAudioMode
    /// Rating sources shown on the Home hero banner and media detail pages (default `[.imdb]`).
    /// Nil means use default (`[.imdb]`); an explicit empty array `[]` hides all ratings.
    public var ratingSources: [RatingSource]?
    /// Whether in-app notifications are shown and recorded for this user (default `true`).
    /// Nil means use default (`true`) and is omitted on PATCH so older clients don't erase it.
    public var notificationsEnabled: Bool?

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
        animeAudio: AnimeAudioMode = .defaultMode,
        ratingSources: [RatingSource]? = nil,
        notificationsEnabled: Bool? = nil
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
        self.ratingSources = ratingSources
        self.notificationsEnabled = notificationsEnabled
    }

    /// Whether in-app notifications are enabled (default `true` when unset).
    public var isNotificationsEnabled: Bool {
        notificationsEnabled ?? true
    }

    /// The rating sources to display: stored selection, or `[.imdb]` when never customized.
    public var effectiveRatingSources: [RatingSource] {
        ratingSources ?? RatingSource.defaultSources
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
        self.animeAudio = AnimeAudioMode(serverValue: try container.decodeIfPresent(String.self, forKey: .animeAudio)) ?? .defaultMode
        if let rawSources = try container.decodeIfPresent([String].self, forKey: .ratingSources) {
            self.ratingSources = rawSources.compactMap { RatingSource(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }
        } else {
            self.ratingSources = nil
        }
        self.notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)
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
        case ratingSources = "rating_sources"
        case notificationsEnabled = "notifications_enabled"
    }
}

public struct UserDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String
    public let role: String
    public let avatarURL: String?
    public let avatarIcon: String?
    public let allLibraries: Bool
    public let canRequest: Bool
    public let autoApproveRequests: Bool
    public let totpEnabled: Bool
    public let totpRequired: Bool
    public let maxContentRating: String?
    public let isKids: Bool
    public let hasPin: Bool
    public let isManaged: Bool
    public let householdVisible: Bool
    public let preferences: UserPreferences

    public init(
        id: String,
        username: String,
        displayName: String,
        role: String,
        avatarURL: String? = nil,
        avatarIcon: String? = nil,
        allLibraries: Bool,
        canRequest: Bool,
        autoApproveRequests: Bool,
        totpEnabled: Bool,
        totpRequired: Bool,
        maxContentRating: String? = nil,
        isKids: Bool = false,
        hasPin: Bool = false,
        isManaged: Bool = false,
        householdVisible: Bool = false,
        preferences: UserPreferences
    ) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.role = role
        self.avatarURL = avatarURL
        self.avatarIcon = avatarIcon
        self.allLibraries = allLibraries
        self.canRequest = canRequest
        self.autoApproveRequests = autoApproveRequests
        self.totpEnabled = totpEnabled
        self.totpRequired = totpRequired
        self.maxContentRating = maxContentRating
        self.isKids = isKids
        self.hasPin = hasPin
        self.isManaged = isManaged
        self.householdVisible = householdVisible
        self.preferences = preferences
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decode(String.self, forKey: .displayName)
        role = try c.decode(String.self, forKey: .role)
        avatarURL = try c.decodeIfPresent(String.self, forKey: .avatarURL)
        avatarIcon = try c.decodeIfPresent(String.self, forKey: .avatarIcon)
        allLibraries = try c.decodeIfPresent(Bool.self, forKey: .allLibraries) ?? false
        canRequest = try c.decodeIfPresent(Bool.self, forKey: .canRequest) ?? false
        autoApproveRequests = try c.decodeIfPresent(Bool.self, forKey: .autoApproveRequests) ?? false
        totpEnabled = try c.decodeIfPresent(Bool.self, forKey: .totpEnabled) ?? false
        totpRequired = try c.decodeIfPresent(Bool.self, forKey: .totpRequired) ?? false
        maxContentRating = try c.decodeIfPresent(String.self, forKey: .maxContentRating)
        isKids = try c.decodeIfPresent(Bool.self, forKey: .isKids) ?? false
        hasPin = try c.decodeIfPresent(Bool.self, forKey: .hasPin) ?? false
        isManaged = try c.decodeIfPresent(Bool.self, forKey: .isManaged) ?? false
        householdVisible = try c.decodeIfPresent(Bool.self, forKey: .householdVisible) ?? false
        preferences = try c.decodeIfPresent(UserPreferences.self, forKey: .preferences) ?? UserPreferences()
    }

    public var isAdmin: Bool { role == "admin" }
    public var needsTOTPEnrollment: Bool { totpRequired && !totpEnabled }

    enum CodingKeys: String, CodingKey {
        case id, username, role, preferences
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case avatarIcon = "avatar_icon"
        case allLibraries = "all_libraries"
        case canRequest = "can_request"
        case autoApproveRequests = "auto_approve_requests"
        case totpEnabled = "totp_enabled"
        case totpRequired = "totp_required"
        case maxContentRating = "max_content_rating"
        case isKids = "is_kids"
        case hasPin = "has_pin"
        case isManaged = "is_managed"
        case householdVisible = "household_visible"
    }
}

public struct UserProfileDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String
    public let role: String
    public let avatarURL: String?
    public let avatarIcon: String?
    public let allLibraries: Bool
    public let canRequest: Bool
    public let autoApproveRequests: Bool
    public let totpEnabled: Bool
    public let totpRequired: Bool
    public let maxContentRating: String?
    public let isKids: Bool
    public let hasPin: Bool
    public let isManaged: Bool
    public let householdVisible: Bool
    public let libraryIDs: [String]
    public let preferences: UserPreferences
    public let activeSessions: Int
    public let lastLoginAt: Date?
    public let createdAt: Date
    public let updatedAt: Date

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decode(String.self, forKey: .displayName)
        role = try c.decode(String.self, forKey: .role)
        avatarURL = try c.decodeIfPresent(String.self, forKey: .avatarURL)
        avatarIcon = try c.decodeIfPresent(String.self, forKey: .avatarIcon)
        allLibraries = try c.decodeIfPresent(Bool.self, forKey: .allLibraries) ?? false
        canRequest = try c.decodeIfPresent(Bool.self, forKey: .canRequest) ?? false
        autoApproveRequests = try c.decodeIfPresent(Bool.self, forKey: .autoApproveRequests) ?? false
        totpEnabled = try c.decodeIfPresent(Bool.self, forKey: .totpEnabled) ?? false
        totpRequired = try c.decodeIfPresent(Bool.self, forKey: .totpRequired) ?? false
        maxContentRating = try c.decodeIfPresent(String.self, forKey: .maxContentRating)
        isKids = try c.decodeIfPresent(Bool.self, forKey: .isKids) ?? false
        hasPin = try c.decodeIfPresent(Bool.self, forKey: .hasPin) ?? false
        isManaged = try c.decodeIfPresent(Bool.self, forKey: .isManaged) ?? false
        householdVisible = try c.decodeIfPresent(Bool.self, forKey: .householdVisible) ?? false
        libraryIDs = try c.decodeIfPresent([String].self, forKey: .libraryIDs) ?? []
        preferences = try c.decodeIfPresent(UserPreferences.self, forKey: .preferences) ?? UserPreferences()
        activeSessions = try c.decodeIfPresent(Int.self, forKey: .activeSessions) ?? 0
        lastLoginAt = try c.decodeIfPresent(Date.self, forKey: .lastLoginAt)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    public var asUserDTO: UserDTO {
        UserDTO(
            id: id,
            username: username,
            displayName: displayName,
            role: role,
            avatarURL: avatarURL,
            avatarIcon: avatarIcon,
            allLibraries: allLibraries,
            canRequest: canRequest,
            autoApproveRequests: autoApproveRequests,
            totpEnabled: totpEnabled,
            totpRequired: totpRequired,
            maxContentRating: maxContentRating,
            isKids: isKids,
            hasPin: hasPin,
            isManaged: isManaged,
            householdVisible: householdVisible,
            preferences: preferences
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, username, role, preferences
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case avatarIcon = "avatar_icon"
        case allLibraries = "all_libraries"
        case canRequest = "can_request"
        case autoApproveRequests = "auto_approve_requests"
        case totpEnabled = "totp_enabled"
        case totpRequired = "totp_required"
        case maxContentRating = "max_content_rating"
        case isKids = "is_kids"
        case hasPin = "has_pin"
        case isManaged = "is_managed"
        case householdVisible = "household_visible"
        case libraryIDs = "library_ids"
        case activeSessions = "active_sessions"
        case lastLoginAt = "last_login_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct ProfileSummaryDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    public let avatarURL: String?
    public let avatarIcon: String?
    public let isKids: Bool
    public let hasPin: Bool
    public let isManaged: Bool
    public let maxContentRating: String?
    public let current: Bool
    /// What switching to this profile needs from the caller, as the server reports it for the
    /// current profile: `.pin` (its own PIN), `.ownerPIN` (the household owner's PIN) or
    /// `.ownerPassword` (the owner's password). `nil` means nothing.
    public let switchRequires: ProfileSwitchRequirement?

    /// The prompt to show before switching: the server's `switch_requires`, or the profile's own
    /// PIN for servers that do not report it.
    public var effectiveSwitchRequirement: ProfileSwitchRequirement? {
        switchRequires ?? (hasPin ? .pin : nil)
    }

    public init(
        id: String,
        displayName: String,
        avatarURL: String? = nil,
        avatarIcon: String? = nil,
        isKids: Bool = false,
        hasPin: Bool = false,
        isManaged: Bool = false,
        maxContentRating: String? = nil,
        current: Bool = false,
        switchRequires: ProfileSwitchRequirement? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.avatarIcon = avatarIcon
        self.isKids = isKids
        self.hasPin = hasPin
        self.isManaged = isManaged
        self.maxContentRating = maxContentRating
        self.current = current
        self.switchRequires = switchRequires
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        avatarURL = try c.decodeIfPresent(String.self, forKey: .avatarURL)
        avatarIcon = try c.decodeIfPresent(String.self, forKey: .avatarIcon)
        isKids = try c.decodeIfPresent(Bool.self, forKey: .isKids) ?? false
        hasPin = try c.decodeIfPresent(Bool.self, forKey: .hasPin) ?? false
        isManaged = try c.decodeIfPresent(Bool.self, forKey: .isManaged) ?? false
        maxContentRating = try c.decodeIfPresent(String.self, forKey: .maxContentRating)
        current = try c.decodeIfPresent(Bool.self, forKey: .current) ?? false
        // Unknown future values decode as nil rather than failing the whole profile list.
        switchRequires = (try? c.decodeIfPresent(String.self, forKey: .switchRequires))
            .flatMap { $0 }
            .flatMap(ProfileSwitchRequirement.init(rawValue:))
    }

    enum CodingKeys: String, CodingKey {
        case id, current
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case avatarIcon = "avatar_icon"
        case isKids = "is_kids"
        case hasPin = "has_pin"
        case isManaged = "is_managed"
        case maxContentRating = "max_content_rating"
        case switchRequires = "switch_requires"
    }
}

/// What a profile switch needs (`ProfileSummaryDTO.switch_requires`).
public enum ProfileSwitchRequirement: String, Codable, Sendable, Hashable {
    /// The target profile's own PIN, sent as `pin`.
    case pin
    /// The household owner's PIN, sent as `pin`: a managed profile is switching to a less
    /// restricted profile that has no PIN of its own.
    case ownerPIN = "owner_pin"
    /// The household owner's password, sent as `password` (the owner has no PIN).
    case ownerPassword = "owner_password"
}

public struct CreateProfileRequest: Codable, Sendable, Hashable {
    public let displayName: String
    public let avatarIcon: String?
    public let isKids: Bool?
    public let maxContentRating: String?
    public let pin: String?
    public let allLibraries: Bool?
    public let libraryIDs: [String]?

    public init(
        displayName: String,
        avatarIcon: String? = nil,
        isKids: Bool? = nil,
        maxContentRating: String? = nil,
        pin: String? = nil,
        allLibraries: Bool? = nil,
        libraryIDs: [String]? = nil
    ) {
        self.displayName = displayName
        self.avatarIcon = avatarIcon
        self.isKids = isKids
        self.maxContentRating = maxContentRating
        self.pin = pin
        self.allLibraries = allLibraries
        self.libraryIDs = libraryIDs
    }

    enum CodingKeys: String, CodingKey {
        case pin
        case displayName = "display_name"
        case avatarIcon = "avatar_icon"
        case isKids = "is_kids"
        case maxContentRating = "max_content_rating"
        case allLibraries = "all_libraries"
        case libraryIDs = "library_ids"
    }
}

public struct UpdateProfileRequest: Codable, Sendable, Hashable {
    public let displayName: String?
    public let avatarIcon: String?
    public let isKids: Bool?
    public let maxContentRating: String?
    public let pin: String?
    public let allLibraries: Bool?
    public let libraryIDs: [String]?

    public init(
        displayName: String? = nil,
        avatarIcon: String? = nil,
        isKids: Bool? = nil,
        maxContentRating: String? = nil,
        pin: String? = nil,
        allLibraries: Bool? = nil,
        libraryIDs: [String]? = nil
    ) {
        self.displayName = displayName
        self.avatarIcon = avatarIcon
        self.isKids = isKids
        self.maxContentRating = maxContentRating
        self.pin = pin
        self.allLibraries = allLibraries
        self.libraryIDs = libraryIDs
    }

    enum CodingKeys: String, CodingKey {
        case pin
        case displayName = "display_name"
        case avatarIcon = "avatar_icon"
        case isKids = "is_kids"
        case maxContentRating = "max_content_rating"
        case allLibraries = "all_libraries"
        case libraryIDs = "library_ids"
    }
}

public struct ProfilesListResponse: Codable, Sendable, Hashable {
    public let profiles: [ProfileSummaryDTO]

    public init(profiles: [ProfileSummaryDTO] = []) {
        self.profiles = profiles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try c.decodeIfPresent([ProfileSummaryDTO].self, forKey: .profiles) ?? []
    }
}

public struct SwitchProfileRequest: Codable, Sendable, Hashable {
    public let profileID: String
    public let pin: String?
    /// The household owner's password, when the profile's `switchRequires` is `.ownerPassword`.
    public let password: String?
    public let clientKind: String
    public let clientName: String?

    public init(
        profileID: String,
        pin: String? = nil,
        password: String? = nil,
        clientKind: String = "app",
        clientName: String? = nil
    ) {
        self.profileID = profileID
        self.pin = pin
        self.password = password
        self.clientKind = clientKind
        self.clientName = clientName
    }

    enum CodingKeys: String, CodingKey {
        case pin, password
        case profileID = "profile_id"
        case clientKind = "client_kind"
        case clientName = "client_name"
    }
}

public typealias SwitchProfileResponse = TokenResponse

public struct SetPINRequest: Codable, Sendable, Hashable {
    public let pin: String
    public let currentPassword: String?
    public let currentPIN: String?

    public init(
        pin: String,
        currentPassword: String? = nil,
        currentPIN: String? = nil
    ) {
        self.pin = pin
        self.currentPassword = currentPassword
        self.currentPIN = currentPIN
    }

    enum CodingKeys: String, CodingKey {
        case pin
        case currentPassword = "current_password"
        case currentPIN = "current_pin"
    }
}

public struct SetPINResponse: Codable, Sendable, Hashable {
    public let hasPin: Bool

    public init(hasPin: Bool) {
        self.hasPin = hasPin
    }

    enum CodingKeys: String, CodingKey {
        case hasPin = "has_pin"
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

/// `POST /api/v1/auth/device/approve` body: a signed-in device approves another device's
/// RFC 8628 user code (e.g. the iPhone approving the code an Apple TV shows). The server
/// normalizes case, spaces and the dash, so `abcd1234` and `ABCD-1234` both work.
public struct DeviceApproveRequest: Codable, Sendable, Hashable {
    public let userCode: String

    public init(userCode: String) {
        self.userCode = userCode
    }

    enum CodingKeys: String, CodingKey {
        case userCode = "user_code"
    }
}

public struct DeviceApproveResponse: Codable, Sendable, Hashable {
    public let approved: Bool

    public init(approved: Bool) {
        self.approved = approved
    }
}

/// The device behind a pairing code (`POST /api/v1/auth/device/lookup`), shown before it is
/// approved so a code someone else sent you cannot quietly sign their device into your account.
public struct PendingDevice: Codable, Sendable, Hashable {
    public let userCode: String
    public let clientName: String
    public let clientIP: String
    public let requestedAt: Date
    public let expiresAt: Date
    /// The device asked from the approver's address, or both are on the local network.
    public let sameNetwork: Bool

    public init(userCode: String, clientName: String, clientIP: String, requestedAt: Date, expiresAt: Date, sameNetwork: Bool) {
        self.userCode = userCode
        self.clientName = clientName
        self.clientIP = clientIP
        self.requestedAt = requestedAt
        self.expiresAt = expiresAt
        self.sameNetwork = sameNetwork
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userCode = try c.decode(String.self, forKey: .userCode)
        clientName = try c.decodeIfPresent(String.self, forKey: .clientName) ?? ""
        clientIP = try c.decodeIfPresent(String.self, forKey: .clientIP) ?? ""
        requestedAt = try c.decode(Date.self, forKey: .requestedAt)
        expiresAt = try c.decode(Date.self, forKey: .expiresAt)
        sameNetwork = try c.decodeIfPresent(Bool.self, forKey: .sameNetwork) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case userCode = "user_code"
        case clientName = "client_name"
        case clientIP = "client_ip"
        case requestedAt = "requested_at"
        case expiresAt = "expires_at"
        case sameNetwork = "same_network"
    }
}

public struct DeviceDenyResponse: Codable, Sendable, Hashable {
    public let denied: Bool

    public init(denied: Bool) {
        self.denied = denied
    }
}

public struct UpdateSelfProfileRequest: Codable, Sendable, Hashable {
    public var displayName: String?
    public var avatarIcon: String?
    public var preferences: UserPreferences?

    public init(
        displayName: String? = nil,
        avatarIcon: String? = nil,
        preferences: UserPreferences? = nil
    ) {
        self.displayName = displayName
        self.avatarIcon = avatarIcon
        self.preferences = preferences
    }

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case avatarIcon = "avatar_icon"
        case preferences
    }
}
