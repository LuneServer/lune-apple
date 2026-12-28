import SwiftUI
import LuneKit
import LuneUI

/// The room's lobby, shown over the player from the start, while the video loads paused behind it.
/// Everyone says when they're ready; the room begins once all eligible members have (or when the
/// host chooses "Start now for everyone"). Wording follows lune-web's `WatchTogetherLobby`.
struct WatchTogetherLobbyView: View {
    let session: WatchTogetherSession
    let title: String
    let onInvite: () -> Void
    let onLeave: () -> Void

    @State private var isBusy = false
    @State private var errorMessage: String?
    @FocusState private var focus: Focus?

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
        let loadingHere = me?.status != .ready && me?.canWatch != false && me?.playbackFailed != true

        LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 48) {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Text("Watching together")
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(LuneColor.inkSecondary)
                            Text("·")
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(LuneColor.inkMuted)
                            Text(TogetherCode.format(room.code))
                                .font(.system(size: 21, weight: .semibold))
                                .tracking(1.2)
                                .foregroundStyle(LuneColor.ink)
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
                                    status: TogetherText.lobbyStatus(member),
                                    isReady: member.canWatch && member.startReady,
                                    isHost: member.isHost,
                                    isFaded: !member.canWatch || member.status == .away || member.playbackFailed
                                )
                            }
                            ForEach(room.invited) { invitee in
                                lobbyAvatar(
                                    name: invitee.displayName,
                                    avatarURL: invitee.avatarURL,
                                    avatarIcon: invitee.avatarIcon,
                                    status: "Invited",
                                    isReady: false,
                                    isHost: false,
                                    isFaded: true
                                )
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .focusable(false)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(TogetherText.lobbyLine(room: room, memberID: session.memberID))
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(LuneColor.ink.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)

                        if loadingHere {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(LuneColor.inkSecondary)
                                    .scaleEffect(0.65)
                                Text("Getting the video ready…")
                                    .font(.system(size: 20, weight: .regular))
                                    .foregroundStyle(LuneColor.inkSecondary)
                            }
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(LuneColor.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 18) {
                            // One button for both votes, and never disabled while it sends: either
                            // would drop focus.
                            if me?.canWatch != false {
                                LunePrimaryButton(
                                    votedMe ? "Not ready yet" : "I’m ready",
                                    systemImage: votedMe ? "checkmark.circle" : "play"
                                ) {
                                    run { try await session.setStartReady(!votedMe) }
                                }
                                .focused($focus, equals: .startVote)
                            }

                            LuneSecondaryGlassButton("Invite people", systemImage: "person.badge.plus", minHeight: 60) {
                                onInvite()
                            }
                            .focused($focus, equals: .invite)

                            LuneSecondaryGlassButton("Leave", systemImage: "rectangle.portrait.and.arrow.right", minHeight: 60) {
                                onLeave()
                            }
                            .focused($focus, equals: .leave)
                        }

                        if session.isHost && room.members.count > 1 && votes.voted < votes.total {
                            LuneSecondaryGlassButton("Start now for everyone", systemImage: "play.circle.fill", minHeight: 60) {
                                run { try await session.startNow() }
                            }
                            .focused($focus, equals: .forceStart)
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(width: 720, alignment: .leading)
            }
            .focusSection()
            .onAppear {
                let target: Focus = session.canWatch ? .startVote : .invite
                Task { @MainActor in focus = target }
            }
    }

    private func lobbyAvatar(
        name: String,
        avatarURL: String?,
        avatarIcon: String?,
        status: String?,
        isReady: Bool,
        isHost: Bool,
        isFaded: Bool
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
                .opacity(isFaded ? 0.55 : 1)

            HStack(spacing: 4) {
                Text(name)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(isFaded ? LuneColor.inkSecondary : LuneColor.ink)
                    .lineLimit(1)
                if isHost {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            }
            .frame(maxWidth: 112)

            if let status {
                Text(status)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
                    .lineLimit(1)
            }
        }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                try await operation()
            } catch {
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Something went wrong. Try again.")
            }
        }
    }
}
