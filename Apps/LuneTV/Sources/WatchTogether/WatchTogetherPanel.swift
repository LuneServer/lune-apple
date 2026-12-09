import SwiftUI
import LuneKit
import LuneUI

/// The player's Watch Together side panel: room code, invite people by username / favourites /
/// saved groups, who's here and invited, host room settings, and leave.
/// Rooms are started from a movie/episode detail page, never from inside the player.
struct WatchTogetherPanel: View {
    enum InitialFocus {
        case standard
        case invite
    }

    let session: WatchTogetherSession
    var initialFocus: InitialFocus = .standard
    let onClose: () -> Void
    let onLeave: () -> Void

    var body: some View {
        LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 28) {
            WatchTogetherRoomDetails(
                session: session,
                initialFocus: initialFocus,
                onClose: onClose,
                onLeave: onLeave
            )
        }
        .frame(width: 680)
        .focusSection()
    }
}

// MARK: - Room Details

private struct WatchTogetherRoomDetails: View {
    @Environment(AuthSession.self) private var auth

    let session: WatchTogetherSession
    let initialFocus: WatchTogetherPanel.InitialFocus
    let onClose: () -> Void
    let onLeave: () -> Void

    @State private var people: TogetherPeople?
    @State private var username = ""
    @State private var inviteBusyKey: String?
    @State private var inviteResults: [TogetherInviteResult] = []
    @State private var errorMessage: String?
    @FocusState private var focus: Focus?

    private enum Focus: Hashable {
        case usernameField
        case firstSetting
        case leave
    }

    private var canInvite: Bool {
        !session.room.locked || session.isHost
    }

    var body: some View {
        let room = session.room
        let hereUserIDs = Set(room.members.map(\.userID))
        let invitedUserIDs = Set(room.invited.map(\.userID))

        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("ROOM CODE")
                    .font(LuneFont.pill)
                    .tracking(1.4)
                    .foregroundStyle(LuneColor.inkSecondary)
                Text(TogetherCode.format(room.code))
                    .font(.system(size: 62, weight: .bold))
                    .tracking(8)
                    .foregroundStyle(LuneColor.telemetry)
                    .luneTabular()
                    .padding(.top, 4)
                Text(room.locked
                     ? "The room is locked. Only people you invite can join."
                     : "Invite people below, or share this code to join from Settings ▸ Watch Together or the web.")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(LuneColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)

                // MARK: Invite People
                sectionHeader("Invite People")
                if canInvite {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 14) {
                            TextField("Exact username", text: $username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.asciiCapable)
                                .submitLabel(.send)
                                .focused($focus, equals: .usernameField)
                                .onSubmit { inviteTypedUsername() }

                            LuneSecondaryGlassButton(
                                inviteBusyKey == "username" ? "Sending…" : "Invite",
                                systemImage: "paperplane.fill",
                                minHeight: 56
                            ) {
                                inviteTypedUsername()
                            }
                            .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || inviteBusyKey != nil)
                        }

                        if !inviteResults.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(inviteResults.enumerated()), id: \.offset) { _, result in
                                    Text(Self.resultMessage(for: result))
                                        .font(.system(size: 19, weight: .medium))
                                        .foregroundStyle(
                                            (result.status == .invited || result.status == .alreadyHere)
                                            ? LuneColor.ink.opacity(0.85)
                                            : LuneColor.warning
                                        )
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                                    .fill(LuneColor.tone.opacity(0.08))
                            )
                        }

                        if let groups = people?.groups, !groups.isEmpty {
                            Text("SAVED GROUPS")
                                .font(LuneFont.pill)
                                .tracking(1.2)
                                .foregroundStyle(LuneColor.inkMuted)
                                .padding(.top, 8)
                            VStack(spacing: 8) {
                                ForEach(groups) { group in
                                    let pending = group.members.filter {
                                        !hereUserIDs.contains($0.userID) && !invitedUserIDs.contains($0.userID)
                                    }
                                    let allDone = !group.members.isEmpty && pending.isEmpty
                                    WatchTogetherInviteGroupRow(
                                        group: group,
                                        isDone: allDone,
                                        isBusy: inviteBusyKey == "g:\(group.id)",
                                        isDisabled: inviteBusyKey != nil || group.members.isEmpty
                                    ) {
                                        sendInvite(key: "g:\(group.id)", groupIDs: [group.id])
                                    }
                                }
                            }
                        }

                        if let list = people?.people, !list.isEmpty {
                            Text("YOUR PEOPLE")
                                .font(LuneFont.pill)
                                .tracking(1.2)
                                .foregroundStyle(LuneColor.inkMuted)
                                .padding(.top, 8)
                            VStack(spacing: 8) {
                                ForEach(list) { person in
                                    WatchTogetherInvitePersonRow(
                                        person: person,
                                        isHere: hereUserIDs.contains(person.userID),
                                        isInvited: invitedUserIDs.contains(person.userID),
                                        isBusy: inviteBusyKey == "p:\(person.userID)",
                                        isDisabled: inviteBusyKey != nil,
                                        onToggleFavourite: { toggleFavourite(person) },
                                        onInvite: { sendInvite(key: "p:\(person.userID)", userIDs: [person.userID]) }
                                    )
                                }
                            }
                        }
                    }
                } else {
                    Text("The host has locked this room, so only they can invite people.")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(LuneColor.inkSecondary)
                }

                // MARK: Watching
                sectionHeader("\(room.state == .lobby ? "In Lobby" : "Watching") · \(room.members.count) of \(room.maxParticipants)")
                VStack(spacing: 6) {
                    ForEach(room.members) { member in
                        WatchTogetherMemberRow(
                            member: member,
                            inLobby: room.state == .lobby,
                            isMe: member.id == session.memberID,
                            canRemove: session.isHost && member.id != session.memberID,
                            onRemove: { run { try await session.removeMember(member.id) } }
                        )
                    }
                }

                if !room.invited.isEmpty {
                    sectionHeader("Invited · \(room.invited.count)")
                    VStack(spacing: 6) {
                        ForEach(room.invited) { inv in
                            HStack(spacing: 16) {
                                ProfileAvatarCircle(avatarURL: inv.avatarURL, avatarIcon: inv.avatarIcon, size: 48)
                                    .opacity(0.65)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(inv.displayName)
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(LuneColor.ink.opacity(0.85))
                                        .lineLimit(1)
                                    Text("Invited")
                                        .font(.system(size: 18, weight: .regular))
                                        .foregroundStyle(LuneColor.inkSecondary)
                                }
                                Spacer()
                            }
                            .frame(minHeight: 56)
                        }
                    }
                }

                if session.isHost {
                    sectionHeader("Room Settings")
                    VStack(spacing: 10) {
                        WatchTogetherToggleRow(
                            title: "Everyone can control",
                            detail: "Off: only you can play, pause, seek or change episodes.",
                            isOn: room.controlMode == .everyone
                        ) {
                            let next: TogetherControlMode = room.controlMode == .everyone ? .host : .everyone
                            run { try await session.updateSettings(controlMode: next) }
                        }
                        .focused($focus, equals: .firstSetting)
                        WatchTogetherToggleRow(
                            title: "Wait for everyone",
                            detail: "Pause for anyone who’s buffering. Off: slow connections catch up on their own.",
                            isOn: room.waitForAll
                        ) {
                            run { try await session.updateSettings(waitForAll: !room.waitForAll) }
                        }
                        WatchTogetherToggleRow(
                            title: "Lock room",
                            detail: "Only people you invite can join.",
                            isOn: room.locked
                        ) {
                            run { try await session.updateSettings(locked: !room.locked) }
                        }
                    }
                } else if room.controlMode == .host {
                    Text("Only the host can control playback in this room.")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(LuneColor.inkSecondary)
                        .padding(.top, 20)
                }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(LuneColor.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 16)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipped()

            Divider()
                .overlay(LuneColor.tone.opacity(0.14))
                .padding(.top, 16)
                .padding(.bottom, 18)

            HStack(spacing: 16) {
                LuneSecondaryGlassButton(
                    room.state == .lobby ? "Back to Lobby" : "Close",
                    systemImage: room.state == .lobby ? "chevron.left" : "xmark",
                    minHeight: 60,
                    action: onClose
                )

                Spacer(minLength: 8)

                LuneSecondaryGlassButton(
                    "Leave Room",
                    systemImage: "rectangle.portrait.and.arrow.right",
                    minHeight: 60,
                    action: onLeave
                )
                .focused($focus, equals: .leave)
            }
            .padding(.horizontal, 14)
        }
        .task {
            await loadPeople()
        }
        .onAppear {
            let target: Focus
            if initialFocus == .invite && canInvite {
                target = .usernameField
            } else if session.isHost {
                target = .firstSetting
            } else if canInvite {
                target = .usernameField
            } else {
                target = .leave
            }
            Task { @MainActor in focus = target }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(LuneFont.pill)
            .tracking(1.4)
            .foregroundStyle(LuneColor.inkSecondary)
            .luneTabular()
            .padding(.top, 28)
            .padding(.bottom, 12)
    }

    private func loadPeople() async {
        people = (try? await auth.client.togetherPeople()) ?? TogetherPeople()
    }

    private func inviteTypedUsername() {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        guard !cleaned.isEmpty, inviteBusyKey == nil else { return }
        sendInvite(key: "username", usernames: [cleaned], clearUsernameOnSuccess: true)
    }

    private func sendInvite(
        key: String,
        usernames: [String]? = nil,
        userIDs: [String]? = nil,
        groupIDs: [String]? = nil,
        clearUsernameOnSuccess: Bool = false
    ) {
        guard inviteBusyKey == nil else { return }
        inviteBusyKey = key
        errorMessage = nil
        Task {
            defer { inviteBusyKey = nil }
            do {
                let results = try await session.invite(usernames: usernames, userIDs: userIDs, groupIDs: groupIDs)
                inviteResults = results
                if clearUsernameOnSuccess && results.allSatisfy({ $0.status != .unavailable }) {
                    username = ""
                }
                if results.contains(where: { $0.status == .invited }) {
                    await loadPeople()
                }
            } catch {
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t send invites. Try again.")
            }
        }
    }

    private func toggleFavourite(_ person: TogetherPerson) {
        Task {
            do {
                try await auth.client.setTogetherFavourite(userID: person.userID, favourite: !person.favourite)
                await loadPeople()
            } catch {
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t update favourite.")
            }
        }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        Task {
            errorMessage = nil
            do {
                try await operation()
            } catch {
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Something went wrong. Try again.")
            }
        }
    }

    private static func resultMessage(for result: TogetherInviteResult) -> String {
        switch result.status {
        case .invited:
            return "Invited \(result.name)"
        case .alreadyHere:
            return "\(result.name) is already here"
        case .cantWatch:
            return "\(result.name) can’t watch this title"
        case .unavailable:
            return "Couldn’t invite \(result.name). Check the username; they may not be taking invites."
        }
    }
}

// MARK: - Invite Rows

private struct WatchTogetherInviteGroupRow: View {
    let group: TogetherGroup
    let isDone: Bool
    let isBusy: Bool
    let isDisabled: Bool
    let onInvite: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "person.3.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LuneColor.ink)
                .frame(width: 48, height: 48)
                .background(Circle().fill(LuneColor.tone.opacity(0.12)))

            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)
                Text(group.members.isEmpty ? "No one yet" : group.members.map(\.displayName).joined(separator: ", "))
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(LuneColor.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            if isDone {
                Label("Invited", systemImage: "checkmark")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
            } else {
                LuneSecondaryGlassButton(isBusy ? "Sending…" : "Invite", minHeight: 50, action: onInvite)
                    .disabled(isDisabled)
            }
        }
        .frame(minHeight: 58)
    }
}

private struct WatchTogetherInvitePersonRow: View {
    let person: TogetherPerson
    let isHere: Bool
    let isInvited: Bool
    let isBusy: Bool
    let isDisabled: Bool
    let onToggleFavourite: () -> Void
    let onInvite: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            ProfileAvatarCircle(avatarURL: person.avatarURL, avatarIcon: person.avatarIcon, size: 48)
                .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.2), lineWidth: 1))

            VStack(alignment: .leading, spacing: 2) {
                Text(person.displayName)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)
                Text(person.household ? "Your household" : "@\(person.username)")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(LuneColor.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            LuneIconGlassButton(
                systemImage: person.favourite ? "star.fill" : "star",
                accessibilityLabel: person.favourite ? "Remove \(person.displayName) from favourites" : "Add \(person.displayName) to favourites",
                foregroundColor: person.favourite ? LuneColor.warning : LuneColor.inkSecondary,
                size: 48,
                action: onToggleFavourite
            )

            if isHere {
                Text("Here")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
                    .frame(minWidth: 96, alignment: .trailing)
            } else if isInvited {
                Label("Invited", systemImage: "checkmark")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
            } else {
                LuneSecondaryGlassButton(isBusy ? "Sending…" : "Invite", minHeight: 50, action: onInvite)
                    .disabled(isDisabled)
            }
        }
        .frame(minHeight: 58)
    }
}

// MARK: - Member Row

private struct WatchTogetherMemberRow: View {
    let member: TogetherMember
    let inLobby: Bool
    let isMe: Bool
    let canRemove: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 18) {
            ProfileAvatarCircle(avatarURL: member.avatarURL, avatarIcon: member.avatarIcon, size: 56)
                .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.2), lineWidth: 1))
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 3))
                        .offset(x: 2, y: 2)
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(member.displayName)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(LuneColor.ink)
                        .lineLimit(1)
                    if isMe {
                        Text("(you)")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                    if member.isHost {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LuneColor.inkSecondary)
                            .accessibilityLabel("Host")
                    }
                }
                Text(statusLabel)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
            }

            Spacer(minLength: 12)

            if canRemove {
                LuneIconGlassButton(
                    systemImage: "person.fill.xmark",
                    accessibilityLabel: "Remove \(member.displayName)",
                    size: 52,
                    action: onRemove
                )
            }
        }
        .frame(minHeight: 64)
    }

    private var statusLabel: String {
        if !member.canWatch { return "Can’t watch this title" }
        if inLobby {
            if member.status == .away { return "Away" }
            return member.startReady ? "Ready to start" : "Not ready yet"
        }
        switch member.status {
        case .ready: return "Ready"
        case .buffering: return "Buffering…"
        case .away: return "Away"
        case .loading: return "Loading…"
        }
    }

    private var statusColor: Color {
        if !member.canWatch || member.status == .away { return LuneColor.inkMuted }
        if inLobby { return member.startReady ? LuneColor.healthy : LuneColor.warning }
        return member.status == .ready ? LuneColor.healthy : LuneColor.warning
    }
}

// MARK: - Toggle Row

/// A focusable On/Off row (tvOS has no compact switch outside a `Form`), styled like the
/// player's glass capsules: white platter with Obsidian ink when focused.
private struct WatchTogetherToggleRow: View {
    let title: String
    let detail: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            WatchTogetherToggleLabel(title: title, detail: detail, isOn: isOn)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

private struct WatchTogetherToggleLabel: View {
    let title: String
    let detail: String
    let isOn: Bool

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(isFocused ? LuneColor.onAccent : LuneColor.ink)
                Text(detail)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(isFocused ? LuneColor.onAccent.opacity(0.7) : LuneColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Text(isOn ? "On" : "Off")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(isFocused ? LuneColor.onAccent : (isOn ? LuneColor.inkStrong : LuneColor.inkSecondary))
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isFocused ? Color.black.opacity(0.08) : LuneColor.tone.opacity(isOn ? 0.28 : 0.1))
                )
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                .fill(isFocused ? Color.white : LuneColor.tone.opacity(0.08))
        )
        .scaleEffect(isFocused ? 1.02 : 1)
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

// MARK: - Status Pill

/// The player's Watch Together status: who the room waits for, synchronized starts, and toasts
/// for other members' actions. Top-centre Liquid Glass capsule, visible with the HUD hidden.
struct WatchTogetherStatusPill: View {
    let text: String
    let showsSpinner: Bool

    var body: some View {
        HStack(spacing: 14) {
            if showsSpinner {
                ProgressView()
                    .tint(LuneColor.ink)
                    .scaleEffect(0.7)
                    .frame(width: 28, height: 28)
            } else {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(LuneColor.ink)
            }
            Text(text)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(LuneColor.ink)
                .lineLimit(1)
                .luneTabular()
        }
        .padding(.horizontal, 26)
        .frame(minHeight: 60)
        .glassEffect(.regular, in: Capsule())
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
