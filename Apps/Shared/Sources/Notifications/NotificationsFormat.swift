import Foundation
import SwiftUI
import LuneKit
import LuneUI

/// An in-app destination resolved from a notification's `action_path`.
enum NotificationRoute: Hashable, Sendable {
    case requests
    case myList
    case collections
    case library(id: String)
    case item(id: String)
    case series(libraryID: String, title: String)
    case collection(id: String)

    /// The pushed page this route opens on Home, or `nil` for a route that selects a tab.
    var homeDestination: AppDestination? {
        switch self {
        case let .item(id): return .item(id: id)
        case let .series(libraryID, title): return .series(libraryID: libraryID, title: title)
        case let .collection(id): return .collection(id: id)
        case .requests, .myList, .collections, .library: return nil
        }
    }

    /// Maps a same-origin web `action_path` (a lune-web SPA route) to a native client destination
    /// when one exists: `/items/{id}` and `/series/{library}/{title}` (a request that became
    /// available), `/requests` and `/console/requests` (request updates), My List, collections and
    /// libraries. Admin-only console routes without a native screen (e.g. `/console/libraries`,
    /// `/console/network`) return `nil` so tapping them simply marks the notification read.
    static func resolve(
        actionPath: String?,
        canAccessRequests: Bool,
        collectionsEnabled: Bool,
        libraryIDs: Set<String>
    ) -> NotificationRoute? {
        guard let raw = actionPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("/"),
              !raw.hasPrefix("//") else {
            return nil
        }

        // Strip any query string or fragment before matching path segments.
        let pathOnly = raw
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first
            .flatMap { $0.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first }
            .map(String.init) ?? raw

        // Split before decoding so an escaped `/` (`%2F`) inside a title stays in its segment.
        let segments = pathOnly
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).removingPercentEncoding ?? String($0) }

        guard let first = segments.first?.lowercased() else { return nil }

        switch first {
        case "requests":
            return canAccessRequests ? .requests : nil

        case "console":
            if segments.count >= 2, segments[1].lowercased() == "requests", canAccessRequests {
                return .requests
            }
            return nil

        case "watchlist", "my-list", "mylist":
            return .myList

        case "collections":
            guard collectionsEnabled else { return nil }
            if segments.count >= 2, !segments[1].isEmpty {
                return .collection(id: segments[1])
            }
            return .collections

        case "library", "libraries":
            if segments.count >= 2, libraryIDs.contains(segments[1]) {
                return .library(id: segments[1])
            }
            return nil

        case "series":
            guard segments.count >= 3, libraryIDs.contains(segments[1]) else { return nil }
            let title = segments.dropFirst(2).joined(separator: "/")
            return title.isEmpty ? nil : .series(libraryID: segments[1], title: title)

        case "item", "items":
            if segments.count >= 2, !segments[1].isEmpty {
                return .item(id: segments[1])
            }
            return nil

        default:
            return nil
        }
    }
}

/// Shared visual & copy formatting for in-app notifications (matching `lune-web`'s `NotificationsMenu`).
enum NotificationsFormat {
    /// SF Symbol representing the notification's kind and severity.
    static func symbolName(for item: UserNotificationDTO) -> String {
        if item.kind == "security.ip_banned" {
            return "exclamationmark.shield.fill"
        }
        if item.kind.hasPrefix("request.") {
            switch item.severity {
            case .success: return "checkmark.circle.fill"
            case .warning, .error: return "exclamationmark.triangle.fill"
            case .info: return "plus.rectangle.on.folder.fill"
            }
        }
        switch item.severity {
        case .error, .warning: return "exclamationmark.triangle.fill"
        case .success: return "checkmark.circle.fill"
        case .info: return "bell.fill"
        }
    }

    /// Adaptive semantic icon color for the notification's kind and severity. Info is neutral: a
    /// notification is a record of something that happened, not live activity (only the unread
    /// badge is Lunar Blue).
    static func iconColor(for item: UserNotificationDTO) -> Color {
        if item.kind == "security.ip_banned" {
            return LuneColor.warning
        }
        if item.kind.hasPrefix("request.") {
            switch item.severity {
            case .success: return LuneColor.healthy
            case .warning: return LuneColor.warning
            case .error: return LuneColor.danger
            case .info: return LuneColor.inkSecondary
            }
        }
        switch item.severity {
        case .error: return LuneColor.danger
        case .warning: return LuneColor.warning
        case .success: return LuneColor.healthy
        case .info: return LuneColor.inkSecondary
        }
    }

    /// Compact relative timestamp (`Just now`, `5m ago`, `2h ago`, `3d ago`, or short date).
    static func relativeTime(for date: Date, relativeTo now: Date = Date()) -> String {
        let diffSec = max(0, Int(now.timeIntervalSince(date)))
        if diffSec < 60 { return "Just now" }
        if diffSec < 3600 { return "\(diffSec / 60)m ago" }
        if diffSec < 86400 { return "\(diffSec / 3600)h ago" }
        if diffSec < 604800 { return "\(diffSec / 86400)d ago" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Formats the compact badge text (`1`–`99`, `99+`).
    static func badgeLabel(for count: Int) -> String {
        count > 99 ? "99+" : "\(count)"
    }
}
