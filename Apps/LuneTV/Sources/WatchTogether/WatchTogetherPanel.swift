import SwiftUI
import LuneKit
import LuneUI

/// The player's Watch Together side panel: who's watching, the room code, inviting people by
/// username / favourites / saved groups, host room settings, and leave.
/// Rooms are started from a movie/episode detail page, never from inside the player.
///
/// Equatable, and used with `.equatable()`: the player's body re-evaluates on every focus move and
/// clock tick, and its closures would otherwise redraw the whole panel each time. The panel follows
/// the room through `session`, which it observes itself.
struct WatchTogetherPanel: View, Equatable {
    let session: WatchTogetherSession
    let onClose: () -> Void
    let onLeave: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.session === rhs.session
    }

    var body: some View {
        LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 28) {
            WatchTogetherRoomDetails(
                session: session,
                onClose: onClose,
                onLeave: onLeave
            )
        }
        .frame(width: 680)
        .focusSection()
    }
}

// MARK: - Room Details

/// The panel's frame: a scrolling column of sections over Close and Leave. It owns the focus state,
/// so its body runs on every move; each section is its own view and only redraws for its own data.
private struct WatchTogetherRoomDetails: View {
    let session: WatchTogetherSession
    let onClose: () -> Void
    let onLeave: () -> Void

    @FocusState private var focus: Focus?
    @State private var stage = Stage.first

    fileprivate enum Focus: Hashable {
        case usernameField
        case leave
    }

    /// The panel is built over a few frames, so opening it never holds up the screen: first what is
    /// at the top and what takes focus, then the people to invite, then the host's settings.
    private enum Stage: Int, Comparable {
        case first, people, settings

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private var canInvite: Bool {
        !session.room.locked || session.isHost
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    WatchTogetherMembersSection(session: session)
                        .equatable()
                    WatchTogetherInviteSection(session: session, showsPeople: stage >= .people, focus: $focus)
                        .equatable()
                    if stage >= .settings {
                        WatchTogetherSettingsSection(session: session)
                            .equatable()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipped()

            Rectangle()
                .fill(LuneColor.tone.opacity(0.14))
                .frame(height: 1)
                .padding(.horizontal, 14)
                .padding(.top, 16)
                .padding(.bottom, 18)

            HStack(spacing: 16) {
                LuneSecondaryGlassButton(
                    session.isInLobby ? "Back to lobby" : "Close",
                    systemImage: session.isInLobby ? "chevron.left" : "xmark",
                    minHeight: 60,
                    action: onClose
                )

                Spacer(minLength: 8)

                LuneSecondaryGlassButton(
                    "Leave room",
                    systemImage: "rectangle.portrait.and.arrow.right",
                    minHeight: 60,
                    action: onLeave
                )
                .focused($focus, equals: .leave)
            }
            .padding(.horizontal, 14)
        }
        .task {
            for next in [Stage.people, .settings] {
                try? await Task.sleep(for: .milliseconds(60))
                stage = next
            }
            // Already loaded when the room opened; this picks up anyone added since.
            await session.refreshPeople()
        }
        .onAppear {
            let target: Focus = canInvite ? .usernameField : .leave
            Task { @MainActor in focus = target }
        }
    }
}

private struct WatchTogetherSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 23, weight: .semibold))
            .foregroundStyle(LuneColor.ink)
            .luneTabular()
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Watching

private struct WatchTogetherMembersSection: View, Equatable {
    let session: WatchTogetherSession

    @State private var errorMessage: String?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.session === rhs.session
    }

    var body: some View {
        let room = session.room
        let inLobby = room.state == .lobby

        VStack(alignment: .leading, spacing: 6) {
            WatchTogetherSectionTitle(
                title: "\(inLobby ? "In the lobby" : "Watching") · \(room.members.count) of \(room.maxParticipants)"
            )
            .padding(.bottom, 6)

            ForEach(room.members) { member in
                WatchTogetherMemberRow(
                    member: member,
                    inLobby: inLobby,
                    isMe: member.id == session.memberID,
                    canRemove: session.isHost && member.id != session.memberID,
                    onRemove: { remove(member) }
                )
                .equatable()
            }

            ForEach(room.invited) { invitee in
                HStack(spacing: 18) {
                    ProfileAvatarCircle(avatarURL: invitee.avatarURL, avatarIcon: invitee.avatarIcon, size: 56)
                        .opacity(0.65)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(invitee.displayName)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(LuneColor.ink.opacity(0.85))
                            .lineLimit(1)
                        Text("Invited")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(LuneColor.inkSecondary)
                    }
                }
                .frame(minHeight: 64)
            }

            if let errorMessage {
                WatchTogetherPanelError(message: errorMessage)
            }
        }
    }

    private func remove(_ member: TogetherMember) {
        Task {
            errorMessage = nil
            do {
                try await session.removeMember(member.id)
            } catch {
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t remove \(member.displayName). Try again.")
            }
        }
    }
}

private struct WatchTogetherPanelError: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(LuneColor.danger)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }
}

// MARK: - Invite

/// The room code, then inviting by username, group or person. An invitation shows as sent the
/// moment it is pressed, with focus staying on its button, and is taken back if the server refuses.
private struct WatchTogetherInviteSection: View, Equatable {
    let session: WatchTogetherSession
    let showsPeople: Bool
    let focus: FocusState<WatchTogetherRoomDetails.Focus?>.Binding

    @State private var username = ""
    @State private var usernameNote: WatchTogetherInviteNote?
    @State private var isSendingUsername = false
    /// Invitations sent from here ahead of the room's own update: who each row's went to.
    @State private var sent: [String: Set<String>] = [:]
    /// What went wrong with a row's invitation, shown under that person's or group's name.
    @State private var rowNotes: [String: String] = [:]

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.session === rhs.session && lhs.showsPeople == rhs.showsPeople
    }

    var body: some View {
        let room = session.room
        let hereUserIDs = Set(room.members.map(\.userID))
        let invitedUserIDs = Set(room.invited.map(\.userID))

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                WatchTogetherSectionTitle(title: "Room code")
                Spacer(minLength: 12)
                Text(TogetherCode.format(room.code))
                    .font(.system(size: 44, weight: .bold))
                    .tracking(5)
                    .foregroundStyle(LuneColor.ink)
                    .luneTabular()
            }
            .padding(.top, 30)
            Text(room.locked
                 ? "The room is locked. Only people the host invites can join."
                 : "Anyone on this server can join with this code, in Settings or on the web.")
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(LuneColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            WatchTogetherSectionTitle(title: "Invite people")
                .padding(.top, 30)
                .padding(.bottom, 14)

            if !room.locked || session.isHost {
                usernameRow

                if showsPeople, let groups = session.people?.groups, !groups.isEmpty {
                    listTitle("Saved groups")
                    LazyVStack(spacing: 8) {
                        ForEach(groups) { group in
                            let key = "g:\(group.id)"
                            let everyoneIn = !group.members.isEmpty && group.members.allSatisfy {
                                hereUserIDs.contains($0.userID) || invitedUserIDs.contains($0.userID)
                            }
                            WatchTogetherInviteGroupRow(
                                group: group,
                                state: everyoneIn || sent[key] != nil ? .invited : .open,
                                note: rowNotes[key]
                            ) {
                                invite(key: key, to: Set(group.members.map(\.userID)), groupIDs: [group.id])
                            }
                            .equatable()
                        }
                    }
                }

                if showsPeople, let people = session.people?.people, !people.isEmpty {
                    listTitle("Your people")
                    LazyVStack(spacing: 8) {
                        ForEach(people) { person in
                            let key = "p:\(person.userID)"
                            WatchTogetherInvitePersonRow(
                                person: person,
                                state: hereUserIDs.contains(person.userID)
                                    ? .here
                                    : (invitedUserIDs.contains(person.userID) || sent[key] != nil ? .invited : .open),
                                note: rowNotes[key],
                                onToggleFavourite: { toggleFavourite(person) },
                                onInvite: { invite(key: key, to: [person.userID], userIDs: [person.userID]) }
                            )
                            .equatable()
                        }
                    }
                }
            } else {
                Text("The host has locked this room, so only they can invite people.")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(LuneColor.inkSecondary)
            }
        }
        .onChange(of: hereUserIDs.union(invitedUserIDs)) { before, now in
            // Once the room lists them, the room's own word counts: when they decline or leave, the
            // row goes back to Invite in that same update. A second change to `sent` right behind it
            // would not reach the row.
            // Anyone else in a group who declines or leaves opens that group again.
            let gone = before.subtracting(now)
            sent = sent.filter { !$0.value.isSubset(of: now) && $0.value.isDisjoint(with: gone) }
        }
    }

    private var usernameRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                TextField("Exact username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.send)
                    .focused(focus, equals: .usernameField)
                    .onSubmit(inviteTypedUsername)

                LuneSecondaryGlassButton(
                    isSendingUsername ? "Sending…" : "Invite",
                    systemImage: "paperplane.fill",
                    minHeight: 56,
                    action: inviteTypedUsername
                )
            }

            if let usernameNote {
                Text(usernameNote.text)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(usernameNote.isProblem ? LuneColor.warning : LuneColor.ink.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func listTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(LuneColor.inkSecondary)
            .padding(.top, 22)
            .padding(.bottom, 10)
    }

    private func inviteTypedUsername() {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        guard !isSendingUsername else { return }
        guard !cleaned.isEmpty else {
            focus.wrappedValue = .usernameField
            return
        }
        isSendingUsername = true
        usernameNote = nil
        Task {
            defer { isSendingUsername = false }
            do {
                let results = try await session.invite(usernames: [cleaned])
                let problems = results.compactMap(Self.problem)
                if problems.isEmpty {
                    username = ""
                    let isHere = results.contains { $0.status == .alreadyHere }
                    let name = results.first?.name ?? cleaned
                    usernameNote = WatchTogetherInviteNote(text: isHere ? "\(name) is already here" : "Invited \(name)")
                } else {
                    usernameNote = WatchTogetherInviteNote(text: problems.joined(separator: " "), isProblem: true)
                }
            } catch {
                usernameNote = WatchTogetherInviteNote(text: Self.failure(error), isProblem: true)
            }
        }
    }

    private func invite(key: String, to people: Set<String>, userIDs: [String]? = nil, groupIDs: [String]? = nil) {
        guard sent[key] == nil else { return }
        sent[key] = people
        rowNotes[key] = nil
        Task {
            do {
                let results = try await session.invite(userIDs: userIDs, groupIDs: groupIDs)
                let problems = results.compactMap(Self.problem)
                if !problems.isEmpty { rowNotes[key] = problems.joined(separator: " ") }
                // Nobody could be invited: the button offers it again.
                if problems.count == results.count { sent[key] = nil }
            } catch {
                sent[key] = nil
                rowNotes[key] = Self.failure(error)
            }
        }
    }

    private func toggleFavourite(_ person: TogetherPerson) {
        let key = "p:\(person.userID)"
        rowNotes[key] = nil
        Task {
            do {
                try await session.setFavourite(!person.favourite, for: person)
            } catch {
                rowNotes[key] = "Couldn’t save that. Try again."
            }
        }
    }

    private static func problem(_ result: TogetherInviteResult) -> String? {
        switch result.status {
        case .invited, .alreadyHere:
            return nil
        case .cantWatch:
            return "\(result.name) can’t watch this title."
        case .unavailable:
            return "Couldn’t invite \(result.name). They may not be taking invites."
        }
    }

    private static func failure(_ error: Error) -> String {
        WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t send the invite. Try again.")
    }
}

private struct WatchTogetherInviteNote: Equatable {
    let text: String
    var isProblem = false
}

private enum WatchTogetherInviteState {
    case open
    case invited
    case here
}

/// Invite, or "Invited" / "Here" once that's done. It stays the same button throughout, so pressing
/// it never takes focus away from the row.
private struct WatchTogetherInviteButton: View {
    let name: String
    let state: WatchTogetherInviteState
    let action: () -> Void

    private var title: String {
        switch state {
        case .open: "Invite"
        case .invited: "Invited"
        case .here: "Here"
        }
    }

    var body: some View {
        LuneSecondaryGlassButton(title, systemImage: state == .invited ? "checkmark" : nil, minHeight: 50) {
            if state == .open { action() }
        }
        .opacity(state == .open ? 1 : 0.7)
        .accessibilityLabel(state == .open ? "Invite \(name)" : "\(name), \(title)")
    }
}

/// Name, second line (or what went wrong with the invitation) and the row's buttons. Rows are
/// `Equatable` on their data, so an update redraws only the row it is about.
private struct WatchTogetherInviteGroupRow: View, Equatable {
    let group: TogetherGroup
    let state: WatchTogetherInviteState
    let note: String?
    let onInvite: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.group == rhs.group && lhs.state == rhs.state && lhs.note == rhs.note
    }

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "person.3.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LuneColor.ink)
                .frame(width: 48, height: 48)
                .background(Circle().fill(LuneColor.tone.opacity(0.12)))

            WatchTogetherInviteRowText(
                title: group.name,
                detail: group.members.isEmpty ? "No one yet" : group.members.map(\.displayName).joined(separator: ", "),
                note: note
            )

            Spacer(minLength: 12)

            if !group.members.isEmpty {
                WatchTogetherInviteButton(name: group.name, state: state, action: onInvite)
            }
        }
        .frame(minHeight: 58)
    }
}

private struct WatchTogetherInvitePersonRow: View, Equatable {
    let person: TogetherPerson
    let state: WatchTogetherInviteState
    let note: String?
    let onToggleFavourite: () -> Void
    let onInvite: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.person == rhs.person && lhs.state == rhs.state && lhs.note == rhs.note
    }

    var body: some View {
        HStack(spacing: 16) {
            ProfileAvatarCircle(avatarURL: person.avatarURL, avatarIcon: person.avatarIcon, size: 48)
                .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.2), lineWidth: 1))

            WatchTogetherInviteRowText(
                title: person.displayName,
                detail: person.household ? "Your household" : "@\(person.username)",
                note: note
            )

            Spacer(minLength: 12)

            LuneIconGlassButton(
                systemImage: person.favourite ? "star.fill" : "star",
                accessibilityLabel: person.favourite
                    ? "Remove \(person.displayName) from favorites"
                    : "Add \(person.displayName) to favorites",
                foregroundColor: person.favourite ? LuneColor.warning : LuneColor.inkSecondary,
                size: 48,
                action: onToggleFavourite
            )

            WatchTogetherInviteButton(name: person.displayName, state: state, action: onInvite)
        }
        .frame(minHeight: 58)
    }
}

private struct WatchTogetherInviteRowText: View {
    let title: String
    let detail: String
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(LuneColor.ink)
                .lineLimit(1)
            Text(note ?? detail)
                .font(.system(size: 18, weight: note == nil ? .regular : .medium))
                .foregroundStyle(note == nil ? LuneColor.inkSecondary : LuneColor.warning)
                .lineLimit(note == nil ? 1 : 3)
        }
    }
}

// MARK: - Room Settings

private struct WatchTogetherSettingsSection: View, Equatable {
    let session: WatchTogetherSession

    @State private var errorMessage: String?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.session === rhs.session
    }

    var body: some View {
        let room = session.room

        VStack(alignment: .leading, spacing: 10) {
            if session.isHost {
                WatchTogetherSectionTitle(title: "Room settings")
                    .padding(.top, 30)
                    .padding(.bottom, 4)
                WatchTogetherToggleRow(
                    title: "Everyone can control",
                    detail: "Off: only you can play, pause, seek or change episodes.",
                    isOn: room.controlMode == .everyone
                ) {
                    let next: TogetherControlMode = room.controlMode == .everyone ? .host : .everyone
                    run { try await session.updateSettings(controlMode: next) }
                }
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
            } else if room.controlMode == .host {
                Text("Only the host can control playback in this room.")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(LuneColor.inkSecondary)
                    .padding(.top, 24)
            }

            if let errorMessage {
                WatchTogetherPanelError(message: errorMessage)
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
}

// MARK: - Member Row

private struct WatchTogetherMemberRow: View, Equatable {
    let member: TogetherMember
    let inLobby: Bool
    let isMe: Bool
    let canRemove: Bool
    let onRemove: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.member == rhs.member && lhs.inLobby == rhs.inLobby && lhs.isMe == rhs.isMe && lhs.canRemove == rhs.canRemove
    }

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
        if member.playbackFailed && member.status != .away { return "The video won’t play for them" }
        if inLobby {
            if member.status == .away { return "Away" }
            return member.startReady ? "Ready" : "Not ready yet"
        }
        switch member.status {
        case .ready: return "Ready"
        case .buffering: return "Buffering…"
        case .away: return "Away"
        case .loading: return "Loading…"
        }
    }

    private var statusColor: Color {
        if !member.canWatch || member.status == .away || member.playbackFailed { return LuneColor.inkMuted }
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
