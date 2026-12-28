import SwiftUI
import LuneKit
import LuneUI

/// In-app notifications sheet for iPhone and iPad.
struct NotificationsSheetView: View {
    let libraries: [LibraryDTO]
    let onNavigate: @MainActor (NotificationRoute) -> Void

    @Environment(AuthSession.self) private var session
    @Environment(NotificationsStore.self) private var notifications
    @Environment(\.dismiss) private var dismiss

    private var libraryIDSet: Set<String> {
        Set(libraries.map(\.id))
    }

    var body: some View {
        NavigationStack {
            Group {
                if notifications.items.isEmpty && notifications.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if notifications.items.isEmpty {
                    ContentUnavailableView(
                        "No notifications",
                        systemImage: "bell.slash",
                        description: Text("Request updates and alerts will appear here.")
                    )
                } else {
                    List {
                        ForEach(notifications.items) { item in
                            let route = NotificationRoute.resolve(
                                actionPath: item.actionPath,
                                canAccessRequests: session.canAccessRequests,
                                collectionsEnabled: session.collectionsEnabled,
                                libraryIDs: libraryIDSet
                            )
                            NotificationRowView(item: item, isNavigable: route != nil) {
                                handleSelect(item: item, route: route)
                            }
                            .listRowBackground(
                                item.read ? Color.clear : LuneColor.tone.opacity(0.04)
                            )
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    Task { await notifications.dismiss(id: item.id) }
                                } label: {
                                    Label("Dismiss", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                if !item.read {
                                    Button {
                                        Task { await notifications.markRead(id: item.id) }
                                    } label: {
                                        Label("Mark read", systemImage: "checkmark.circle")
                                    }
                                    .tint(LuneColor.inkSecondary)
                                }
                            }
                            .contextMenu {
                                if !item.read {
                                    Button {
                                        Task { await notifications.markRead(id: item.id) }
                                    } label: {
                                        Label("Mark as read", systemImage: "checkmark.circle")
                                    }
                                }
                                Button(role: .destructive) {
                                    Task { await notifications.dismiss(id: item.id) }
                                } label: {
                                    Label("Dismiss", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        await notifications.refresh(enabled: session.notificationsEnabled)
                    }
                }
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !notifications.items.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            if notifications.unreadCount > 0 {
                                Button {
                                    Task { await notifications.markAllRead() }
                                } label: {
                                    Label("Mark all read", systemImage: "checkmark.circle")
                                }
                            }
                            Button(role: .destructive) {
                                Task { await notifications.clearAll() }
                            } label: {
                                Label("Clear all", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("Notification actions")
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task {
            await notifications.refresh(enabled: session.notificationsEnabled)
        }
    }

    private func handleSelect(item: UserNotificationDTO, route: NotificationRoute?) {
        if !item.read {
            Task { await notifications.markRead(id: item.id) }
        }
        if let route {
            dismiss()
            onNavigate(route)
        }
    }
}

private struct NotificationRowView: View {
    let item: UserNotificationDTO
    let isNavigable: Bool
    let onSelect: () -> Void

    private var iconColor: Color {
        NotificationsFormat.iconColor(for: item)
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: NotificationsFormat.symbolName(for: item))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 32, height: 32)
                    .background(iconColor.opacity(0.14), in: Circle())
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if !item.read {
                            Circle()
                                .fill(LuneColor.telemetry)
                                .frame(width: 7, height: 7)
                                .accessibilityLabel("Unread")
                        }
                        Text(item.title)
                            .font(.subheadline.weight(item.read ? .medium : .semibold))
                            .foregroundStyle(item.read ? LuneColor.inkSecondary : LuneColor.ink)
                            .lineLimit(2)
                    }

                    if let body = item.body, !body.isEmpty {
                        Text(body)
                            .font(.caption)
                            .foregroundStyle(LuneColor.inkMuted)
                            .lineLimit(3)
                    }

                    Text(NotificationsFormat.relativeTime(for: item.createdAt))
                        .font(.caption2)
                        .foregroundStyle(LuneColor.inkMuted)
                        .luneTabular()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isNavigable {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LuneColor.inkMuted)
                        .padding(.top, 8)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
