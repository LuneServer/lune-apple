import SwiftUI
import LuneKit
import LuneUI

/// Apple TV Notifications inbox, merging live Watch Together invites with persistent per-user
/// notifications (mirroring `lune-web`'s `NotificationsMenu`). Laid out like `SettingsView` and
/// `WatchTogetherPeopleView` (summary column on the left, native grouped `Form` on the right) on an
/// opaque `LuneColor.canvas` background.
struct NotificationsView: View {
    let libraries: [LibraryDTO]
    let onNavigate: @MainActor (NotificationRoute) -> Void
    let onAcceptTogetherInvite: @MainActor (TogetherInvite) async -> Void

    @Environment(AuthSession.self) private var session
    @Environment(NotificationsStore.self) private var notifications
    @Environment(WatchTogetherCoordinator.self) private var together
    @Environment(\.colorScheme) private var colorScheme

    @State private var busyRoomID: String?
    @State private var selectedInvite: TogetherInvite?
    @State private var showClearAllConfirmation = false
    @FocusState private var isClearAllFocused: Bool

    private var pendingInvites: [TogetherInvite] {
        guard session.systemInfo?.watchTogetherEnabled == true else { return [] }
        return together.invites
    }

    private var libraryIDSet: Set<String> {
        Set(libraries.map(\.id))
    }

    private var isEmpty: Bool {
        pendingInvites.isEmpty && notifications.items.isEmpty
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            HStack(spacing: 0) {
                summaryColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        width * 0.38
                    }

                rightForm
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .confirmationDialog(
            "Clear all notifications?",
            isPresented: $showClearAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear all", role: .destructive) {
                Task { await notifications.clearAll() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every notification in your inbox across all devices.")
        }
        .watchTogetherInviteErrorAlert(together)
        .confirmationDialog(
            selectedInvite.map { "\($0.fromDisplayName) invited you to watch \(together.itemTitle(for: $0))" } ?? "",
            isPresented: Binding(
                get: { selectedInvite != nil },
                set: { if !$0 { selectedInvite = nil } }
            ),
            titleVisibility: .visible,
            presenting: selectedInvite
        ) { invite in
            Button("Join") { respond(to: invite, accept: true) }
            Button("Decline", role: .destructive) { respond(to: invite, accept: false) }
            Button("Cancel", role: .cancel) {}
        } message: { invite in
            Text(Self.inviteStatus(invite))
        }
        .task {
            await notifications.refresh(enabled: session.notificationsEnabled)
        }
    }

    // MARK: - Left Column (Summary)

    private var summaryColumn: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)

            Image(systemName: isEmpty ? "bell" : "bell.badge")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(LuneColor.ink)
                .frame(width: 140, height: 140)
                .background(Circle().fill(LuneColor.tone.opacity(0.12)))
                .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.2), lineWidth: 1.5))

            VStack(spacing: 10) {
                Text("Notifications")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)

                Text(summarySubtitle)
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            if notifications.unreadCount > 0 || !pendingInvites.isEmpty {
                HStack(spacing: 10) {
                    if notifications.unreadCount > 0 {
                        LuneGlassPill("\(NotificationsFormat.badgeLabel(for: notifications.unreadCount)) Unread")
                    }
                    if !pendingInvites.isEmpty {
                        LuneGlassPill(pendingInvites.count == 1 ? "1 invite" : "\(pendingInvites.count) invites")
                    }
                }
            }

            Group {
                if notifications.isLoading && isEmpty {
                    HStack(spacing: 14) {
                        ProgressView()
                            .tint(LuneColor.inkSecondary)
                        Text("Loading notifications…")
                            .font(LuneFont.cardSubtitle)
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 48)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
    }

    private var summarySubtitle: String {
        let hasUnseen = notifications.unreadCount > 0 || !pendingInvites.isEmpty
        if hasUnseen || (isEmpty && notifications.isLoading) {
            return "Watch Together invites, request updates, and alerts."
        }
        return "You're all caught up."
    }

    // MARK: - Right Column (Native tvOS Form)

    private var rightForm: some View {
        Form {
            if !pendingInvites.isEmpty {
                Section {
                    SettingsSectionHeader("Watch Together invites")
                    ForEach(pendingInvites) { invite in
                        inviteRow(invite)
                    }
                }
            }

            Section {
                SettingsSectionHeader("Inbox")

                if notifications.items.isEmpty {
                    if !notifications.isLoading {
                        Text("Request updates and alerts appear here.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(notifications.items) { item in
                        let route = NotificationRoute.resolve(
                            actionPath: item.actionPath,
                            canAccessRequests: session.canAccessRequests,
                            collectionsEnabled: session.collectionsEnabled,
                            libraryIDs: libraryIDSet
                        )
                        NotificationFormRow(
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

                    SettingsSectionFooter("Press and hold a notification to mark it read or dismiss it.")
                }
            }

            if !notifications.items.isEmpty {
                Section {
                    if notifications.unreadCount > 0 {
                        Button {
                            Task { await notifications.markAllRead() }
                        } label: {
                            Label("Mark all as read", systemImage: "checkmark.circle")
                        }
                    }

                    Button {
                        showClearAllConfirmation = true
                    } label: {
                        Label("Clear all", systemImage: "trash")
                            .fontWeight(isClearAllFocused ? .semibold : .regular)
                            .foregroundStyle(isClearAllFocused ? LuneColor.dangerOnLight : LuneColor.danger)
                    }
                    .focused($isClearAllFocused)
                }
            }
        }
        .formStyle(.grouped)
        // Same Light-mode ink fix as Settings (see `SettingsView.rightSettingsForm`).
        .modifier(LightModeFormInk(isLight: colorScheme == .light))
        .scrollClipDisabled()
        .contentMargins(.horizontal, 40, for: .scrollContent)
        .padding(.trailing, 48)
    }

    // MARK: - Watch Together Invites

    private func inviteRow(_ invite: TogetherInvite) -> some View {
        Button {
            guard busyRoomID == nil else { return }
            selectedInvite = invite
        } label: {
            HStack(spacing: 16) {
                ProfileAvatarCircle(
                    avatarURL: invite.fromAvatarURL,
                    avatarIcon: invite.fromAvatarIcon,
                    size: 46
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(invite.fromDisplayName) invited you to watch \(together.itemTitle(for: invite))")
                        .fontWeight(.semibold)
                        .lineLimit(2)
                    Text(inviteSubtitle(invite))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if busyRoomID == invite.roomID {
                    ProgressView()
                } else {
                    Text("Join")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func inviteSubtitle(_ invite: TogetherInvite) -> String {
        var parts = [Self.inviteStatus(invite)]
        if let invitedAt = invite.invitedAt {
            parts.append(NotificationsFormat.relativeTime(for: invitedAt))
        }
        return parts.joined(separator: " · ")
    }

    private static func inviteStatus(_ invite: TogetherInvite) -> String {
        let people = invite.memberCount == 1 ? "person" : "people"
        let state = invite.state == .lobby ? "Waiting to start" : "Already watching"
        return "\(state) · \(invite.memberCount) \(people) in room"
    }

    private func respond(to invite: TogetherInvite, accept: Bool) {
        guard busyRoomID == nil else { return }
        busyRoomID = invite.roomID
        Task {
            defer { busyRoomID = nil }
            if accept {
                await onAcceptTogetherInvite(invite)
            } else {
                await together.answerDecline(invite)
            }
        }
    }
}

/// One inbox notification as a native grouped-form row. The severity icon keeps its colour
/// off focus and flips to dark ink on the white focus platter, like the rest of the row.
private struct NotificationFormRow: View {
    let item: UserNotificationDTO
    let isNavigable: Bool
    let onSelect: () -> Void
    let onMarkRead: () -> Void
    let onDismiss: () -> Void

    @FocusState private var isFocused: Bool

    private var iconColor: Color {
        NotificationsFormat.iconColor(for: item)
    }

    private var focusedIconColor: Color {
        item.severity == .error ? LuneColor.dangerOnLight : LuneColor.onAccent
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 16) {
                Image(systemName: NotificationsFormat.symbolName(for: item))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isFocused ? focusedIconColor : iconColor)
                    .frame(width: 46, height: 46)
                    .background(
                        Circle().fill(isFocused ? LuneColor.onAccent.opacity(0.10) : iconColor.opacity(0.16))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .fontWeight(item.read ? .regular : .semibold)
                        .lineLimit(2)

                    if let body = item.body, !body.isEmpty {
                        Text(body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    Text(NotificationsFormat.relativeTime(for: item.createdAt))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .luneTabular()
                }

                Spacer(minLength: 16)

                if !item.read {
                    Circle()
                        .fill(isFocused ? LuneColor.onAccent : LuneColor.telemetry)
                        .frame(width: 12, height: 12)
                        .accessibilityLabel("Unread")
                }

                if isNavigable {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .focused($isFocused)
        .contextMenu {
            if !item.read {
                Button(action: onMarkRead) {
                    Label("Mark as read", systemImage: "checkmark.circle")
                }
            }
            Button(role: .destructive, action: onDismiss) {
                Label("Dismiss", systemImage: "trash")
            }
        }
    }
}
