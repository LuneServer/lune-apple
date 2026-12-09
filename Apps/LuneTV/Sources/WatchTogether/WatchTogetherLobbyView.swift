import SwiftUI
import LuneKit
import LuneUI

/// The room's lobby, shown over the player while the video loads paused behind it.
/// Everyone presses Start when they're ready; the room begins once all eligible members vote
/// (or when the host chooses "Start now for everyone").
struct WatchTogetherLobbyView: View {
    let session: WatchTogetherSession
    let title: String
    let onInvite: () -> Void
    let onLeave: () -> Void

    @State private var busy: BusyAction?
    @State private var errorMessage: String?
    @FocusState private var focus: Focus?

    private enum BusyAction {
        case vote
        case start
    }

    private enum Focus: Hashable {
        case startVote
        case forceStart
        case invite
        case leave
    }

    var body: some View {
        let room = session.room
        let me = session.me
        let votedMe = me?.startReady ?? false
        let votes = room.lobbyVotes
        let pendingNames = room.members
            .filter { $0.canWatch && $0.status != .away && !$0.startReady && $0.id != session.memberID }
            .map(\.displayName)
        let loadingHere = me?.status != .ready && me?.canWatch != false

        ZStack {
            Color.black.opacity(0.64)
                .ignoresSafeArea()

            LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 48) {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Text("WATCH TOGETHER")
                                .font(LuneFont.pill)
                                .tracking(1.6)
                                .foregroundStyle(LuneColor.inkSecondary)
                            Text("·")
                                .font(LuneFont.pill)
                                .foregroundStyle(LuneColor.inkMuted)
                            Text(TogetherCode.format(room.code))
                                .font(LuneFont.pill)
                                .tracking(1.8)
                                .foregroundStyle(LuneColor.telemetry)
                                .luneTabular()
                        }

                        Text(title)
                            .font(LuneFont.sectionTitle)
                            .foregroundStyle(LuneColor.ink)
                            .lineLimit(2)
                    }

                    // People in the room + pending invitees
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 28) {
                            ForEach(room.members) { member in
                                lobbyAvatar(
                                    name: member.id == session.memberID ? "You" : member.displayName,
                                    avatarURL: member.avatarURL,
                                    avatarIcon: member.avatarIcon,
                                    isReady: member.startReady,
                                    isHost: member.isHost,
                                    isInvited: false
                                )
                            }
                            ForEach(room.invited) { invitee in
                                lobbyAvatar(
                                    name: invitee.displayName,
                                    avatarURL: invitee.avatarURL,
                                    avatarIcon: invitee.avatarIcon,
                                    isReady: false,
                                    isHost: false,
                                    isInvited: true
                                )
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .focusable(false)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(summaryText(room: room, votedMe: votedMe, votes: votes, pendingNames: pendingNames))
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(LuneColor.ink.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)

                        if loadingHere {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(LuneColor.inkSecondary)
                                    .scaleEffect(0.65)
                                Text("Loading the video…")
                                    .font(.system(size: 20, weight: .regular))
                                    .foregroundStyle(LuneColor.inkSecondary)
                            }
                        }

                        if me?.canWatch == false {
                            Text("Your profile can’t watch this title.")
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(LuneColor.warning)
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(LuneColor.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    VStack(alignment: .leading, spacing: 16) {
                        GlassEffectContainer(spacing: 18) {
                            HStack(spacing: 18) {
                                if votedMe {
                                    LuneSecondaryGlassButton(
                                        busy == .vote ? "Updating…" : "Not Ready Yet",
                                        systemImage: "checkmark.circle.fill",
                                        isActive: true,
                                        minHeight: 60
                                    ) {
                                        run(.vote) { try await session.setStartReady(false) }
                                    }
                                    .focused($focus, equals: .startVote)
                                    .disabled(busy != nil || me?.canWatch == false)
                                } else {
                                    LunePrimaryButton(
                                        busy == .vote ? "Starting…" : "Start",
                                        systemImage: "play.fill"
                                    ) {
                                        run(.vote) { try await session.setStartReady(true) }
                                    }
                                    .focused($focus, equals: .startVote)
                                    .disabled(busy != nil || me?.canWatch == false)
                                    .opacity(me?.canWatch == false ? 0.5 : 1)
                                }

                                LuneSecondaryGlassButton("Invite People", systemImage: "person.badge.plus", minHeight: 60) {
                                    onInvite()
                                }
                                .focused($focus, equals: .invite)

                                LuneSecondaryGlassButton("Leave", systemImage: "rectangle.portrait.and.arrow.right", minHeight: 60) {
                                    onLeave()
                                }
                                .focused($focus, equals: .leave)
                            }
                        }

                        if session.isHost && room.members.count > 1 && votes.voted < votes.total {
                            LuneSecondaryGlassButton(
                                busy == .start ? "Starting…" : "Start Now for Everyone",
                                systemImage: "play.circle.fill",
                                minHeight: 60
                            ) {
                                run(.start) { try await session.startNow() }
                            }
                            .focused($focus, equals: .forceStart)
                            .disabled(busy != nil)
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(width: 720, alignment: .leading)
            }
            .focusSection()
        }
        .onAppear {
            Task { @MainActor in focus = .startVote }
        }
    }

    private func lobbyAvatar(
        name: String,
        avatarURL: String?,
        avatarIcon: String?,
        isReady: Bool,
        isHost: Bool,
        isInvited: Bool
    ) -> some View {
        VStack(spacing: 10) {
            ProfileAvatarCircle(avatarURL: avatarURL, avatarIcon: avatarIcon, size: 76)
                .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.22), lineWidth: 1))
                .overlay(alignment: .bottomTrailing) {
                    if isReady {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(LuneColor.onAccent)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(LuneColor.healthy))
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.75), lineWidth: 3))
                            .offset(x: 3, y: 3)
                    }
                }
                .opacity(isInvited ? 0.55 : 1)

            HStack(spacing: 4) {
                Text(name)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(isInvited ? LuneColor.inkSecondary : LuneColor.ink)
                    .lineLimit(1)
                if isHost {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            }
            .frame(maxWidth: 112)

            if isInvited {
                Text("Invited")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(LuneColor.inkMuted)
            }
        }
    }

    private func summaryText(
        room: TogetherRoom,
        votedMe: Bool,
        votes: (voted: Int, total: Int),
        pendingNames: [String]
    ) -> String {
        if room.members.count == 1 {
            return "It’s just you so far. Invite people, then press Start."
        }
        if votedMe && !pendingNames.isEmpty {
            return "Waiting for \(WatchTogetherCoordinator.formatNames(pendingNames)) to press Start…"
        }
        if votedMe {
            return "Starting…"
        }
        return "\(votes.voted) of \(votes.total) ready. Playback starts once everyone presses Start."
    }

    private func run(_ kind: BusyAction, _ operation: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        busy = kind
        errorMessage = nil
        Task {
            defer { busy = nil }
            do {
                try await operation()
            } catch {
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Something went wrong. Try again.")
            }
        }
    }
}
