import Foundation

// MARK: - Watch Together DTOs
//
// Mirrors `internal/together` + `internal/api/together.go` in `lune`. Rooms are ephemeral and
// in-memory on the server; they own only a shared clock (item, play state, and the position at a
// server time). Every member negotiates their own playback through the normal endpoint.

/// The room's playback state. `lobby` waits for everyone to press Start; `waiting` holds until
/// every member is buffered and ready.
public enum TogetherPlaybackState: String, Codable, Sendable, Hashable {
    case lobby
    case playing
    case paused
    case waiting

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TogetherPlaybackState(rawValue: raw) ?? .paused
    }
}

/// A member's status. Clients report `loading` / `ready` / `buffering`; `away` is derived by the
/// server after 10 s without a heartbeat.
public enum TogetherMemberStatus: String, Codable, Sendable, Hashable {
    case loading
    case ready
    case buffering
    case away

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TogetherMemberStatus(rawValue: raw) ?? .loading
    }
}

/// Status this client reports for its own player (`away` is server-derived only).
public enum TogetherLocalStatus: String, Codable, Sendable, Hashable {
    case loading
    case ready
    case buffering
}

/// Who may play, pause, seek or change the item.
public enum TogetherControlMode: String, Codable, Sendable, Hashable {
    case everyone
    case host

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TogetherControlMode(rawValue: raw) ?? .everyone
    }
}

/// Kinds of `last_action`. `stall` and `resume` are recorded by the server, never requested.
public enum TogetherActionKind: String, Codable, Sendable, Hashable {
    case play
    case pause
    case seek
    case setItem = "set_item"
    case stall
    case resume
    case ready
    case unready
    case start
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TogetherActionKind(rawValue: raw) ?? .unknown
    }
}

/// Commands a member can send to `POST /api/v1/together/{id}/control`.
public enum TogetherControlAction: String, Codable, Sendable, Hashable {
    case play
    case pause
    case seek
    case setItem = "set_item"
    case ready
    case unready
    case start
}

/// Why a membership ended (`together.closed` reasons, plus client-side `error`).
public enum TogetherCloseReason: String, Codable, Sendable, Hashable {
    case roomEnded = "room_ended"
    case left
    case removed
    case replaced
    case error
}

public struct TogetherMember: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let userID: String
    public let displayName: String
    public let avatarURL: String?
    public let avatarIcon: String?
    public let isHost: Bool
    public let status: TogetherMemberStatus
    public let canWatch: Bool
    /// The member's lobby vote ("ready to start"). Cleared once playback begins.
    public let startReady: Bool
    /// Their player stopped with an error and isn't trying any more (servers after v0.10.2).
    public let playbackFailed: Bool
    public let positionMS: Int64
    public let joinedAt: Date?

    public init(
        id: String,
        userID: String,
        displayName: String,
        avatarURL: String? = nil,
        avatarIcon: String? = nil,
        isHost: Bool = false,
        status: TogetherMemberStatus = .loading,
        canWatch: Bool = true,
        startReady: Bool = false,
        playbackFailed: Bool = false,
        positionMS: Int64 = 0,
        joinedAt: Date? = nil
    ) {
        self.id = id
        self.userID = userID
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.avatarIcon = avatarIcon
        self.isHost = isHost
        self.status = status
        self.canWatch = canWatch
        self.startReady = startReady
        self.playbackFailed = playbackFailed
        self.positionMS = positionMS
        self.joinedAt = joinedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userID = try c.decodeIfPresent(String.self, forKey: .userID) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        avatarURL = try c.decodeIfPresent(String.self, forKey: .avatarURL)
        avatarIcon = try c.decodeIfPresent(String.self, forKey: .avatarIcon)
        isHost = try c.decodeIfPresent(Bool.self, forKey: .isHost) ?? false
        status = try c.decodeIfPresent(TogetherMemberStatus.self, forKey: .status) ?? .loading
        canWatch = try c.decodeIfPresent(Bool.self, forKey: .canWatch) ?? true
        startReady = try c.decodeIfPresent(Bool.self, forKey: .startReady) ?? false
        playbackFailed = try c.decodeIfPresent(Bool.self, forKey: .playbackFailed) ?? false
        positionMS = try c.decodeIfPresent(Int64.self, forKey: .positionMS) ?? 0
        joinedAt = try c.decodeIfPresent(Date.self, forKey: .joinedAt)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case avatarIcon = "avatar_icon"
        case isHost = "is_host"
        case status
        case canWatch = "can_watch"
        case startReady = "start_ready"
        case playbackFailed = "playback_failed"
        case positionMS = "position_ms"
        case joinedAt = "joined_at"
    }
}

/// The most recent change to the room's playback, for "Sam paused" toasts.
public struct TogetherAction: Codable, Sendable, Hashable {
    public let kind: TogetherActionKind
    public let memberID: String?
    public let displayName: String?
    public let positionMS: Int64
    public let at: Date

    public init(kind: TogetherActionKind, memberID: String? = nil, displayName: String? = nil, positionMS: Int64 = 0, at: Date) {
        self.kind = kind
        self.memberID = memberID
        self.displayName = displayName
        self.positionMS = positionMS
        self.at = at
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case memberID = "member_id"
        case displayName = "display_name"
        case positionMS = "position_ms"
        case at
    }
}

/// A pending invitee as room members see them.
public struct TogetherRoomInvitee: Codable, Sendable, Hashable, Identifiable {
    public let userID: String
    public let displayName: String
    public let avatarURL: String?
    public let avatarIcon: String?
    public let invitedBy: String
    public let invitedAt: Date?

    public var id: String { userID }

    public init(
        userID: String,
        displayName: String,
        avatarURL: String? = nil,
        avatarIcon: String? = nil,
        invitedBy: String = "",
        invitedAt: Date? = nil
    ) {
        self.userID = userID
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.avatarIcon = avatarIcon
        self.invitedBy = invitedBy
        self.invitedAt = invitedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userID = try c.decode(String.self, forKey: .userID)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        avatarURL = try c.decodeIfPresent(String.self, forKey: .avatarURL)
        avatarIcon = try c.decodeIfPresent(String.self, forKey: .avatarIcon)
        invitedBy = try c.decodeIfPresent(String.self, forKey: .invitedBy) ?? ""
        invitedAt = try c.decodeIfPresent(Date.self, forKey: .invitedAt)
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case avatarIcon = "avatar_icon"
        case invitedBy = "invited_by"
        case invitedAt = "invited_at"
    }
}

/// A pending Watch Together invitation as the invitee sees it.
public struct TogetherInvite: Codable, Sendable, Hashable, Identifiable {
    public let roomID: String
    public let code: String
    public let itemID: String
    public let state: TogetherPlaybackState
    public let fromUserID: String
    public let fromDisplayName: String
    public let fromAvatarURL: String?
    public let fromAvatarIcon: String?
    public let memberCount: Int
    public let invitedAt: Date?

    public var id: String { roomID }

    public init(
        roomID: String,
        code: String,
        itemID: String,
        state: TogetherPlaybackState = .lobby,
        fromUserID: String = "",
        fromDisplayName: String,
        fromAvatarURL: String? = nil,
        fromAvatarIcon: String? = nil,
        memberCount: Int = 1,
        invitedAt: Date? = nil
    ) {
        self.roomID = roomID
        self.code = code
        self.itemID = itemID
        self.state = state
        self.fromUserID = fromUserID
        self.fromDisplayName = fromDisplayName
        self.fromAvatarURL = fromAvatarURL
        self.fromAvatarIcon = fromAvatarIcon
        self.memberCount = memberCount
        self.invitedAt = invitedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomID = try c.decode(String.self, forKey: .roomID)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        itemID = try c.decode(String.self, forKey: .itemID)
        state = try c.decodeIfPresent(TogetherPlaybackState.self, forKey: .state) ?? .lobby
        fromUserID = try c.decodeIfPresent(String.self, forKey: .fromUserID) ?? ""
        fromDisplayName = try c.decodeIfPresent(String.self, forKey: .fromDisplayName) ?? ""
        fromAvatarURL = try c.decodeIfPresent(String.self, forKey: .fromAvatarURL)
        fromAvatarIcon = try c.decodeIfPresent(String.self, forKey: .fromAvatarIcon)
        memberCount = try c.decodeIfPresent(Int.self, forKey: .memberCount) ?? 1
        invitedAt = try c.decodeIfPresent(Date.self, forKey: .invitedAt)
    }

    enum CodingKeys: String, CodingKey {
        case roomID = "room_id"
        case code
        case itemID = "item_id"
        case state
        case fromUserID = "from_user_id"
        case fromDisplayName = "from_display_name"
        case fromAvatarURL = "from_avatar_url"
        case fromAvatarIcon = "from_avatar_icon"
        case memberCount = "member_count"
        case invitedAt = "invited_at"
    }
}

/// Full room state. Every update carries a complete snapshot, so a missed one is corrected by the next.
///
/// While `state == .playing`, the expected position is `positionMS + max(0, serverNow − anchorServerTimeMS)`;
/// an anchor in the future is a synchronized start (hold at `positionMS` until then).
public struct TogetherRoom: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let code: String
    /// Increments on every playback-state change.
    public let seq: UInt64
    /// Increments on every timeline discontinuity (seek, item change).
    public let epoch: UInt64
    public let itemID: String
    public let state: TogetherPlaybackState
    public let positionMS: Int64
    public let anchorServerTimeMS: Int64
    public let serverTimeMS: Int64
    public let durationMS: Int64?
    public let controlMode: TogetherControlMode
    public let waitForAll: Bool
    public let locked: Bool
    public let hostMemberID: String
    public let maxParticipants: Int
    public let members: [TogetherMember]
    /// People invited who haven't joined or declined yet.
    public let invited: [TogetherRoomInvitee]
    public let lastAction: TogetherAction?
    public let createdAt: Date?

    public init(
        id: String,
        code: String,
        seq: UInt64 = 1,
        epoch: UInt64 = 0,
        itemID: String,
        state: TogetherPlaybackState = .lobby,
        positionMS: Int64 = 0,
        anchorServerTimeMS: Int64 = 0,
        serverTimeMS: Int64 = 0,
        durationMS: Int64? = nil,
        controlMode: TogetherControlMode = .everyone,
        waitForAll: Bool = true,
        locked: Bool = false,
        hostMemberID: String = "",
        maxParticipants: Int = 8,
        members: [TogetherMember] = [],
        invited: [TogetherRoomInvitee] = [],
        lastAction: TogetherAction? = nil,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.code = code
        self.seq = seq
        self.epoch = epoch
        self.itemID = itemID
        self.state = state
        self.positionMS = positionMS
        self.anchorServerTimeMS = anchorServerTimeMS
        self.serverTimeMS = serverTimeMS
        self.durationMS = durationMS
        self.controlMode = controlMode
        self.waitForAll = waitForAll
        self.locked = locked
        self.hostMemberID = hostMemberID
        self.maxParticipants = maxParticipants
        self.members = members
        self.invited = invited
        self.lastAction = lastAction
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        seq = try c.decodeIfPresent(UInt64.self, forKey: .seq) ?? 0
        epoch = try c.decodeIfPresent(UInt64.self, forKey: .epoch) ?? 0
        itemID = try c.decode(String.self, forKey: .itemID)
        state = try c.decodeIfPresent(TogetherPlaybackState.self, forKey: .state) ?? .paused
        positionMS = try c.decodeIfPresent(Int64.self, forKey: .positionMS) ?? 0
        anchorServerTimeMS = try c.decodeIfPresent(Int64.self, forKey: .anchorServerTimeMS) ?? 0
        serverTimeMS = try c.decodeIfPresent(Int64.self, forKey: .serverTimeMS) ?? 0
        durationMS = try c.decodeIfPresent(Int64.self, forKey: .durationMS)
        controlMode = try c.decodeIfPresent(TogetherControlMode.self, forKey: .controlMode) ?? .everyone
        waitForAll = try c.decodeIfPresent(Bool.self, forKey: .waitForAll) ?? true
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        hostMemberID = try c.decodeIfPresent(String.self, forKey: .hostMemberID) ?? ""
        maxParticipants = try c.decodeIfPresent(Int.self, forKey: .maxParticipants) ?? 8
        members = try c.decodeIfPresent([TogetherMember].self, forKey: .members) ?? []
        invited = try c.decodeIfPresent([TogetherRoomInvitee].self, forKey: .invited) ?? []
        lastAction = try c.decodeIfPresent(TogetherAction.self, forKey: .lastAction)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case code
        case seq
        case epoch
        case itemID = "item_id"
        case state
        case positionMS = "position_ms"
        case anchorServerTimeMS = "anchor_server_time_ms"
        case serverTimeMS = "server_time_ms"
        case durationMS = "duration_ms"
        case controlMode = "control_mode"
        case waitForAll = "wait_for_all"
        case locked
        case hostMemberID = "host_member_id"
        case maxParticipants = "max_participants"
        case members
        case invited
        case lastAction = "last_action"
        case createdAt = "created_at"
    }

    public func member(id: String) -> TogetherMember? {
        members.first { $0.id == id }
    }

    /// Members holding the room up while it waits (can watch, not ready, not away, still trying).
    public var waitingOn: [TogetherMember] {
        members.filter { $0.canWatch && !$0.playbackFailed && $0.status != .ready && $0.status != .away }
    }

    /// Lobby Start votes: how many eligible (can watch, not away) members have voted ready.
    public var lobbyVotes: (voted: Int, total: Int) {
        let eligible = members.filter { $0.canWatch && $0.status != .away }
        return (eligible.filter(\.startReady).count, eligible.count)
    }
}

/// `POST /api/v1/together`, `/join` and `GET /api/v1/together/{id}` response.
public struct TogetherRoomResponse: Codable, Sendable, Hashable {
    public let room: TogetherRoom
    /// The caller's own membership in the room.
    public let memberID: String

    public init(room: TogetherRoom, memberID: String) {
        self.room = room
        self.memberID = memberID
    }

    enum CodingKeys: String, CodingKey {
        case room
        case memberID = "member_id"
    }
}

/// A joinable room hosted within the caller's household.
public struct TogetherRoomSummary: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let code: String
    public let itemID: String
    public let state: TogetherPlaybackState
    public let hostDisplayName: String
    public let memberCount: Int

    public init(id: String, code: String, itemID: String, state: TogetherPlaybackState, hostDisplayName: String, memberCount: Int) {
        self.id = id
        self.code = code
        self.itemID = itemID
        self.state = state
        self.hostDisplayName = hostDisplayName
        self.memberCount = memberCount
    }

    enum CodingKeys: String, CodingKey {
        case id
        case code
        case itemID = "item_id"
        case state
        case hostDisplayName = "host_display_name"
        case memberCount = "member_count"
    }
}

/// `GET /api/v1/together`: the room this session is in (if any), household rooms, and invites.
public struct TogetherOverview: Codable, Sendable, Hashable {
    public let current: TogetherRoomResponse?
    public let joinable: [TogetherRoomSummary]
    public let invites: [TogetherInvite]

    public init(
        current: TogetherRoomResponse? = nil,
        joinable: [TogetherRoomSummary] = [],
        invites: [TogetherInvite] = []
    ) {
        self.current = current
        self.joinable = joinable
        self.invites = invites
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        current = try c.decodeIfPresent(TogetherRoomResponse.self, forKey: .current)
        joinable = try c.decodeIfPresent([TogetherRoomSummary].self, forKey: .joinable) ?? []
        invites = try c.decodeIfPresent([TogetherInvite].self, forKey: .invites) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case current
        case joinable
        case invites
    }
}

// MARK: - People, Groups & Invites

/// Who may send Watch Together invites to this user. `nobody` blocks everyone, including household.
public enum TogetherInvitePolicy: String, Codable, Sendable, Hashable, CaseIterable {
    case everyone
    case favourites
    case nobody

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TogetherInvitePolicy(rawValue: raw) ?? .everyone
    }
}

public struct TogetherPerson: Codable, Sendable, Hashable, Identifiable {
    public let userID: String
    public let username: String
    public let displayName: String
    public let avatarURL: String?
    public let avatarIcon: String?
    public let favourite: Bool
    public let household: Bool
    public let lastWatchedAt: Date?

    public var id: String { userID }

    public init(
        userID: String,
        username: String,
        displayName: String,
        avatarURL: String? = nil,
        avatarIcon: String? = nil,
        favourite: Bool = false,
        household: Bool = false,
        lastWatchedAt: Date? = nil
    ) {
        self.userID = userID
        self.username = username
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.avatarIcon = avatarIcon
        self.favourite = favourite
        self.household = household
        self.lastWatchedAt = lastWatchedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userID = try c.decode(String.self, forKey: .userID)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        avatarURL = try c.decodeIfPresent(String.self, forKey: .avatarURL)
        avatarIcon = try c.decodeIfPresent(String.self, forKey: .avatarIcon)
        favourite = try c.decodeIfPresent(Bool.self, forKey: .favourite) ?? false
        household = try c.decodeIfPresent(Bool.self, forKey: .household) ?? false
        lastWatchedAt = try c.decodeIfPresent(Date.self, forKey: .lastWatchedAt)
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case username
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case avatarIcon = "avatar_icon"
        case favourite
        case household
        case lastWatchedAt = "last_watched_at"
    }
}

public struct TogetherGroup: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let members: [TogetherPerson]

    public init(id: String, name: String, members: [TogetherPerson] = []) {
        self.id = id
        self.name = name
        self.members = members
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        members = try c.decodeIfPresent([TogetherPerson].self, forKey: .members) ?? []
    }
}

public struct TogetherPeople: Codable, Sendable, Hashable {
    public let people: [TogetherPerson]
    public let groups: [TogetherGroup]
    public let invitePolicy: TogetherInvitePolicy

    public init(
        people: [TogetherPerson] = [],
        groups: [TogetherGroup] = [],
        invitePolicy: TogetherInvitePolicy = .everyone
    ) {
        self.people = people
        self.groups = groups
        self.invitePolicy = invitePolicy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = try c.decodeIfPresent([TogetherPerson].self, forKey: .people) ?? []
        groups = try c.decodeIfPresent([TogetherGroup].self, forKey: .groups) ?? []
        invitePolicy = try c.decodeIfPresent(TogetherInvitePolicy.self, forKey: .invitePolicy) ?? .everyone
    }

    enum CodingKeys: String, CodingKey {
        case people
        case groups
        case invitePolicy = "invite_policy"
    }

    /// The same people with one favourite changed, everyone keeping their place.
    public func settingFavourite(_ favourite: Bool, userID: String) -> TogetherPeople {
        TogetherPeople(
            people: people.map { person in
                guard person.userID == userID else { return person }
                return TogetherPerson(
                    userID: person.userID,
                    username: person.username,
                    displayName: person.displayName,
                    avatarURL: person.avatarURL,
                    avatarIcon: person.avatarIcon,
                    favourite: favourite,
                    household: person.household,
                    lastWatchedAt: person.lastWatchedAt
                )
            },
            groups: groups,
            invitePolicy: invitePolicy
        )
    }
}

public enum TogetherInviteResultStatus: String, Codable, Sendable, Hashable {
    case invited
    case alreadyHere = "already_here"
    case cantWatch = "cant_watch"
    case unavailable

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TogetherInviteResultStatus(rawValue: raw) ?? .unavailable
    }
}

public struct TogetherInviteResult: Codable, Sendable, Hashable {
    public let name: String
    public let userID: String?
    public let status: TogetherInviteResultStatus

    public init(name: String, userID: String? = nil, status: TogetherInviteResultStatus) {
        self.name = name
        self.userID = userID
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case name
        case userID = "user_id"
        case status
    }
}

public struct TogetherInviteResponse: Codable, Sendable, Hashable {
    public let results: [TogetherInviteResult]

    public init(results: [TogetherInviteResult] = []) {
        self.results = results
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = try c.decodeIfPresent([TogetherInviteResult].self, forKey: .results) ?? []
    }
}

/// `POST /api/v1/together/{id}/heartbeat` response, for clock sync and spotting missed updates.
public struct TogetherHeartbeatAck: Codable, Sendable, Hashable {
    public let serverTimeMS: Int64
    public let seq: UInt64
    public let epoch: UInt64

    public init(serverTimeMS: Int64, seq: UInt64, epoch: UInt64) {
        self.serverTimeMS = serverTimeMS
        self.seq = seq
        self.epoch = epoch
    }

    enum CodingKeys: String, CodingKey {
        case serverTimeMS = "server_time_ms"
        case seq
        case epoch
    }
}

// MARK: - Request Bodies

struct CreateTogetherRoomRequest: Encodable, Sendable {
    let itemID: String
    let startPositionMS: Int64
    let controlMode: TogetherControlMode?
    let waitForAll: Bool?

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case startPositionMS = "start_position_ms"
        case controlMode = "control_mode"
        case waitForAll = "wait_for_all"
    }
}

struct JoinTogetherRoomRequest: Encodable, Sendable {
    let code: String
}

struct UpdateTogetherRoomRequest: Encodable, Sendable {
    let controlMode: TogetherControlMode?
    let waitForAll: Bool?
    let locked: Bool?

    enum CodingKeys: String, CodingKey {
        case controlMode = "control_mode"
        case waitForAll = "wait_for_all"
        case locked
    }
}

struct TogetherControlRequest: Encodable, Sendable {
    let action: TogetherControlAction
    let positionMS: Int64?
    let itemID: String?
    let baseSeq: UInt64?

    enum CodingKeys: String, CodingKey {
        case action
        case positionMS = "position_ms"
        case itemID = "item_id"
        case baseSeq = "base_seq"
    }
}

struct TogetherHeartbeatRequest: Encodable, Sendable {
    let status: TogetherLocalStatus
    let positionMS: Int64
    let epoch: UInt64
    /// Sent only when true: servers up to v0.10.2 refuse a body with a field they don't know.
    let playbackFailed: Bool?

    enum CodingKeys: String, CodingKey {
        case status
        case positionMS = "position_ms"
        case epoch
        case playbackFailed = "playback_failed"
    }
}

struct AddTogetherPersonRequest: Encodable, Sendable {
    let username: String
}

struct SetTogetherFavouriteRequest: Encodable, Sendable {
    let favourite: Bool
}

struct SaveTogetherGroupRequest: Encodable, Sendable {
    let name: String
    let memberIDs: [String]

    enum CodingKeys: String, CodingKey {
        case name
        case memberIDs = "member_ids"
    }
}

struct UpdateTogetherGroupRequest: Encodable, Sendable {
    let name: String?
    let memberIDs: [String]?

    enum CodingKeys: String, CodingKey {
        case name
        case memberIDs = "member_ids"
    }
}

struct TogetherSettingsRequest: Encodable, Sendable {
    let invitePolicy: TogetherInvitePolicy

    enum CodingKeys: String, CodingKey {
        case invitePolicy = "invite_policy"
    }
}

struct TogetherInviteRequest: Encodable, Sendable {
    let usernames: [String]?
    let userIDs: [String]?
    let groupIDs: [String]?

    enum CodingKeys: String, CodingKey {
        case usernames
        case userIDs = "user_ids"
        case groupIDs = "group_ids"
    }
}
