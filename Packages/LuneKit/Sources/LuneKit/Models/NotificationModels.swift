import Foundation

/// Visual severity tone of a persistent in-app notification (`UserNotificationDTO.severity`).
public enum NotificationSeverity: String, Codable, Sendable, Hashable, CaseIterable {
    case info
    case success
    case warning
    case error

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        self = NotificationSeverity(rawValue: raw) ?? .info
    }
}

/// A persistent per-user inbox notification (`GET /api/v1/notifications`).
public struct UserNotificationDTO: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let kind: String
    public let title: String
    public let body: String?
    public let severity: NotificationSeverity
    public let actionPath: String?
    public let read: Bool
    public let readAt: Date?
    public let createdAt: Date

    public init(
        id: String,
        kind: String,
        title: String,
        body: String? = nil,
        severity: NotificationSeverity = .info,
        actionPath: String? = nil,
        read: Bool = false,
        readAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.severity = severity
        self.actionPath = actionPath
        self.read = read
        self.readAt = readAt
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        title = try c.decode(String.self, forKey: .title)
        let rawBody = try c.decodeIfPresent(String.self, forKey: .body)
        body = (rawBody?.isEmpty == false) ? rawBody : nil
        severity = try c.decodeIfPresent(NotificationSeverity.self, forKey: .severity) ?? .info
        let rawPath = try c.decodeIfPresent(String.self, forKey: .actionPath)
        actionPath = (rawPath?.isEmpty == false) ? rawPath : nil
        readAt = try c.decodeIfPresent(Date.self, forKey: .readAt)
        read = try c.decodeIfPresent(Bool.self, forKey: .read) ?? (readAt != nil)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }

    /// Returns a copy marked as read (used for immediate optimistic UI updates).
    public func markingRead(at date: Date = Date()) -> UserNotificationDTO {
        guard !read else { return self }
        return UserNotificationDTO(
            id: id,
            kind: kind,
            title: title,
            body: body,
            severity: severity,
            actionPath: actionPath,
            read: true,
            readAt: readAt ?? date,
            createdAt: createdAt
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, body, severity, read
        case actionPath = "action_path"
        case readAt = "read_at"
        case createdAt = "created_at"
    }
}

/// Response payload from `GET /api/v1/notifications`.
public struct UserNotificationsListResponse: Codable, Sendable, Hashable {
    public let notifications: [UserNotificationDTO]
    public let unreadCount: Int

    public init(notifications: [UserNotificationDTO] = [], unreadCount: Int = 0) {
        self.notifications = notifications
        self.unreadCount = unreadCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notifications = try c.decodeIfPresent([UserNotificationDTO].self, forKey: .notifications) ?? []
        unreadCount = try c.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case notifications
        case unreadCount = "unread_count"
    }
}

/// Response payload from `POST /api/v1/notifications/{id}/read` and `/read-all`.
public struct NotificationUnreadCountResponse: Codable, Sendable, Hashable {
    public let unreadCount: Int

    public init(unreadCount: Int = 0) {
        self.unreadCount = unreadCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        unreadCount = try c.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case unreadCount = "unread_count"
    }
}
