import SwiftUI
import LuneKit
import LuneUI

/// 10-foot Apple TV Notifications inbox, merging live Watch Together invites with persistent
/// per-user notifications (mirroring `lune-web`'s `NotificationsMenu`).
struct NotificationsView: View {
    let libraries: [LibraryDTO]
    let onNavigate: @MainActor (NotificationRoute) -> Void
    let onAcceptTogetherInvite: @MainActor (TogetherInvite) async -> Void

    @Environment(AuthSession.self) private var session
    @Environment(NotificationsStore.self) private var notifications
    @Environment(WatchTogetherCoordinator.self) private var together

    @State private var busyRoomID: String?
    @State private var showClearAllConfirmation = false

    private var pendingInvites: [TogetherInvite] {
        guard session.systemInfo?.watchTogetherEnabled == true else { return [] }
        return together.invites
    }

    private var totalBadgeCount: Int {
        notifications.unreadCount + pendingInvites.count
    }

    private var libraryIDSet: Set<String> {
        Set(libraries.map(\.id))
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 36) {
                    headerRow

                    if pendingInvites.isEmpty && notifications.items.isEmpty {
                        if notifications.isLoading {
                            ProgressView()
                                .tint(LuneColor.inkSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 140)
                        } else {
                            emptyState
                        }
                    } else {
                        if !pendingInvites.isEmpty {
                            watchTogetherSection
                        }

                        if !notifications.items.isEmpty {
                            inboxSection
                        }
                    }
                }
                .frame(maxWidth: 1320, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 80)
                .padding(.top, 48)
                .padding(.bottom, 80)
            }
        }
        .confirmationDialog(
            "Clear All Notifications?",
            isPresented: $showClearAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear All", role: .destructive) {
                Task { await notifications.clearAll() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every notification in your inbox across all devices.")
        }
        .task {
            await notifications.refresh(enabled: session.notificationsEnabled)
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 20) {
            HStack(spacing: 16) {
                Text("Notifications")
                    .font(.system(size: 46, weight: .semibold))
                    .tracking(-0.8)
                    .foregroundStyle(LuneColor.ink)

                if totalBadgeCount > 0 {
                    LuneTelemetryPill("\(NotificationsFormat.badgeLabel(for: totalBadgeCount)) Unread")
                }
            }

            Spacer(minLength: 24)

            if !notifications.items.isEmpty {
                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 16) {
                        if notifications.unreadCount > 0 {
                            LuneSecondaryGlassButton(
                                "Mark All Read",
                                systemImage: "checkmark.circle",
                                minHeight: 56
                            ) {
                                Task { await notifications.markAllRead() }
                            }
                        }

                        LuneSecondaryGlassButton(
                            "Clear All",
                            systemImage: "trash",
                            minHeight: 56
                        ) {
                            showClearAllConfirmation = true
                        }
                    }
                }
            }
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "bell.slash")
                .font(.system(size: 56, weight: .regular))
                .foregroundStyle(LuneColor.inkMuted)

            Text("No notifications yet")
                .font(LuneFont.sectionTitle)
                .foregroundStyle(LuneColor.ink)

            Text("Watch Together invites, request updates, and alerts will appear here.")
                .font(LuneFont.body)
                .foregroundStyle(LuneColor.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 680)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 120)
    }

    // MARK: - Watch Together Invites

    private var watchTogetherSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("WATCH TOGETHER INVITES")
                .font(LuneFont.pill)
                .tracking(1.4)
                .foregroundStyle(LuneColor.telemetry)

            ForEach(pendingInvites) { invite in
                let isBusy = busyRoomID == invite.roomID
                HStack(spacing: 22) {
                    ProfileAvatarCircle(
                        avatarURL: invite.fromAvatarURL,
                        avatarIcon: invite.fromAvatarIcon,
                        size: 64
                    )
                    .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.22), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            Label("Watch Together Invite", systemImage: "person.2.fill")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(LuneColor.telemetry)
                            if let invitedAt = invite.invitedAt {
                                Text(NotificationsFormat.relativeTime(for: invitedAt))
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundStyle(LuneColor.inkMuted)
                                    .luneTabular()
                            }
                        }

                        Text("\(invite.fromDisplayName) invited you to watch \(together.itemTitle(for: invite))")
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(LuneColor.ink)
                            .lineLimit(2)

                        Text("\(invite.state == .lobby ? "Waiting to start" : "Already watching") · \(invite.memberCount) \(invite.memberCount == 1 ? "person" : "people") in room")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 14) {
                        LunePrimaryButton("Join", systemImage: "person.2.fill") {
                            guard busyRoomID == nil else { return }
                            busyRoomID = invite.roomID
                            Task {
                                defer { busyRoomID = nil }
                                await onAcceptTogetherInvite(invite)
                            }
                        }
                        .disabled(isBusy)

                        LuneSecondaryGlassButton("Decline", minHeight: 56) {
                            guard busyRoomID == nil else { return }
                            busyRoomID = invite.roomID
                            Task {
                                defer { busyRoomID = nil }
                                try? await together.declineInvite(invite)
                            }
                        }
                        .disabled(isBusy)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous))
            }
        }
    }

    // MARK: - Persistent Inbox

    private var inboxSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !pendingInvites.isEmpty {
                Text("INBOX")
                    .font(LuneFont.pill)
                    .tracking(1.4)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .padding(.top, 8)
            }

            LazyVStack(spacing: 16) {
                ForEach(notifications.items) { item in
                    let route = NotificationRoute.resolve(
                        actionPath: item.actionPath,
                        canAccessRequests: session.canAccessRequests,
                        collectionsEnabled: session.collectionsEnabled,
                        libraryIDs: libraryIDSet
                    )
                    NotificationRowTV(
                        item: item,
                        isNavigable: route != nil,
                        onSelect: {
                            if !item.read {
                                Task { await notifications.markRead(id: item.id) }
                            }
                            if let route {
                                onNavigate(route)
                            }
                        },
                        onMarkRead: {
                            Task { await notifications.markRead(id: item.id) }
                        },
                        onDismiss: {
                            Task { await notifications.dismiss(id: item.id) }
                        }
                    )
                }
            }
        }
    }
}

private struct NotificationRowTV: View {
    let item: UserNotificationDTO
    let isNavigable: Bool
    let onSelect: () -> Void
    let onMarkRead: () -> Void
    let onDismiss: () -> Void

    @FocusState private var isCardFocused: Bool

    private var iconColor: Color {
        NotificationsFormat.iconColor(for: item)
    }

    private var focusedIconColor: Color {
        switch item.severity {
        case .error: return LuneColor.dangerOnLight
        default: return LuneColor.onAccent
        }
    }

    var body: some View {
        HStack(spacing: 18) {
            Button(action: onSelect) {
                HStack(alignment: .center, spacing: 22) {
                    Image(systemName: NotificationsFormat.symbolName(for: item))
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(isCardFocused ? focusedIconColor : iconColor)
                        .frame(width: 52, height: 52)
                        .background(
                            Circle().fill(
                                isCardFocused
                                    ? LuneColor.onAccent.opacity(0.10)
                                    : iconColor.opacity(0.16)
                            )
                        )

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            if !item.read {
                                Circle()
                                    .fill(isCardFocused ? LuneColor.onAccent : LuneColor.telemetry)
                                    .frame(width: 10, height: 10)
                                    .accessibilityLabel("Unread")
                            }
                            Text(item.title)
                                .font(.system(size: 24, weight: item.read ? .medium : .semibold))
                                .foregroundStyle(
                                    isCardFocused
                                        ? LuneColor.onAccent
                                        : (item.read ? LuneColor.inkSecondary : LuneColor.ink)
                                )
                                .lineLimit(2)
                        }

                        if let body = item.body, !body.isEmpty {
                            Text(body)
                                .font(.system(size: 20, weight: .regular))
                                .foregroundStyle(
                                    isCardFocused
                                        ? LuneColor.onAccent.opacity(0.75)
                                        : LuneColor.inkMuted
                                )
                                .lineLimit(2)
                        }

                        Text(NotificationsFormat.relativeTime(for: item.createdAt))
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(
                                isCardFocused
                                    ? LuneColor.onAccent.opacity(0.60)
                                    : LuneColor.inkMuted
                            )
                            .luneTabular()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if isNavigable {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(
                                isCardFocused
                                    ? LuneColor.onAccent.opacity(0.7)
                                    : LuneColor.inkMuted
                            )
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 20)
                .background(
                    RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                        .fill(
                            isCardFocused
                                ? Color.white
                                : (item.read ? LuneColor.tone.opacity(0.06) : LuneColor.tone.opacity(0.11))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                        .strokeBorder(
                            isCardFocused
                                ? Color.clear
                                : LuneColor.tone.opacity(item.read ? 0.12 : 0.22),
                            lineWidth: 1
                        )
                )
                .scaleEffect(isCardFocused ? 1.015 : 1.0)
                .animation(.easeOut(duration: 0.15), value: isCardFocused)
            }
            .buttonStyle(LuneNoPlatterButtonStyle())
            .focused($isCardFocused)
            .contextMenu {
                if !item.read {
                    Button(action: onMarkRead) {
                        Label("Mark as Read", systemImage: "checkmark.circle")
                    }
                }
                Button(role: .destructive, action: onDismiss) {
                    Label("Dismiss", systemImage: "trash")
                }
            }

            LuneIconGlassButton(
                systemImage: "xmark",
                accessibilityLabel: "Dismiss \(item.title)",
                size: 56,
                action: onDismiss
            )
        }
    }
}
