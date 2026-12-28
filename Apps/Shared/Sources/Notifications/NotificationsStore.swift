import Foundation
import Observation
import LuneKit

/// App-wide per-user in-app notifications inbox, kept live by `user.notifications` SSE events
/// and shared across both `LuneiOS` and `LuneTV`.
@Observable
@MainActor
final class NotificationsStore {
    private(set) var items: [UserNotificationDTO] = []
    private(set) var unreadCount: Int = 0
    private(set) var isLoading: Bool = false
    /// Becomes `false` when talking to an older server that returns `404` for `/api/v1/notifications`.
    private(set) var isSupported: Bool = true

    @ObservationIgnored private let client: LuneClient
    @ObservationIgnored private var mutationGeneration: Int = 0
    @ObservationIgnored private var refreshesRunning = 0

    init(client: LuneClient) {
        self.client = client
    }

    /// Loads the latest inbox notifications. Clears local state when `enabled` is `false`.
    func refresh(enabled: Bool, limit: Int = 30) async {
        guard enabled else {
            mutationGeneration &+= 1
            items = []
            unreadCount = 0
            isLoading = false
            return
        }
        guard isSupported else { return }

        let startedGeneration = mutationGeneration
        isLoading = true
        refreshesRunning += 1
        // Even when something was marked read meanwhile and this answer is out of date.
        defer {
            refreshesRunning -= 1
            if refreshesRunning == 0 { isLoading = false }
        }

        do {
            let response = try await client.listUserNotifications(limit: limit)
            guard mutationGeneration == startedGeneration else { return }
            items = response.notifications
            unreadCount = response.unreadCount
        } catch let error as LuneAPIError where error.httpStatus == 404 {
            guard mutationGeneration == startedGeneration else { return }
            isSupported = false
            items = []
            unreadCount = 0
        } catch {
            // Keep existing items on transient failure.
        }
    }

    /// Marks a single notification read optimistically and persists it to the server.
    func markRead(id: String) async {
        var didDecrement = false
        items = items.map { item in
            guard item.id == id, !item.read else { return item }
            didDecrement = true
            return item.markingRead()
        }
        if didDecrement {
            unreadCount = max(0, unreadCount - 1)
        }
        mutationGeneration &+= 1

        do {
            let updatedUnread = try await client.markUserNotificationRead(id: id)
            unreadCount = updatedUnread
        } catch {
            // Leave optimistic UI intact; next SSE/foreground refresh reconciles.
        }
    }

    /// Marks all notifications read optimistically and persists to the server.
    func markAllRead() async {
        items = items.map { $0.read ? $0 : $0.markingRead() }
        unreadCount = 0
        mutationGeneration &+= 1

        do {
            let updatedUnread = try await client.markAllUserNotificationsRead()
            unreadCount = updatedUnread
        } catch {
            // Next refresh reconciles if the request fails transiently.
        }
    }

    /// Dismisses a single notification optimistically and deletes it on the server.
    func dismiss(id: String) async {
        if let target = items.first(where: { $0.id == id }), !target.read {
            unreadCount = max(0, unreadCount - 1)
        }
        items.removeAll { $0.id == id }
        mutationGeneration &+= 1

        try? await client.deleteUserNotification(id: id)
    }

    /// Clears all notifications (read and unread) optimistically and on the server.
    func clearAll() async {
        items = []
        unreadCount = 0
        mutationGeneration &+= 1

        try? await client.clearUserNotifications(all: true)
    }

    /// Resets per-account state on sign-out, server switch, or profile switch.
    func resetForAccountChange() {
        mutationGeneration &+= 1
        items = []
        unreadCount = 0
        isLoading = false
        isSupported = true
    }
}
