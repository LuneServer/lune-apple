import SwiftUI
import LuneKit
import LuneUI

/// Join a Watch Together room by its 6-character code, or pick a room someone in the household
/// is hosting. On success the player opens on the room's item at the shared position.
struct WatchTogetherJoinView: View {
    @Environment(WatchTogetherCoordinator.self) private var together
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var code = ""
    @State private var isJoining = false
    @State private var errorMessage: String?
    @State private var joinable: [TogetherRoomSummary] = []
    @FocusState private var focus: Focus?

    private enum Focus: Hashable {
        case invite(String)
        case field
        case join
        case room(String)
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 56) {
                    VStack(spacing: 30) {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(LuneColor.ink)
                            .frame(width: 96, height: 96)
                            .background(Circle().fill(LuneColor.tone.opacity(0.12)))

                        VStack(spacing: 12) {
                            Text("Join Watch Together")
                                .font(LuneFont.sectionTitle)
                                .foregroundStyle(LuneColor.ink)
                            Text("Accept an invite or enter the 6-character room code.")
                                .font(LuneFont.body)
                                .foregroundStyle(LuneColor.inkSecondary)
                                .multilineTextAlignment(.center)
                        }

                        if !together.invites.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Pending invites")
                                    .font(LuneFont.pill)
                                    .tracking(1.4)
                                    .foregroundStyle(LuneColor.inkSecondary)

                                ForEach(together.invites) { invite in
                                    HStack(spacing: 18) {
                                        ProfileAvatarCircle(
                                            avatarURL: invite.fromAvatarURL,
                                            avatarIcon: invite.fromAvatarIcon,
                                            size: 56
                                        )
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("\(invite.fromDisplayName) · \(together.itemTitle(for: invite))")
                                                .font(.system(size: 23, weight: .semibold))
                                                .foregroundStyle(LuneColor.ink)
                                                .lineLimit(1)
                                            Text("\(invite.state == .lobby ? "Waiting to start" : "Already watching") · \(invite.memberCount) in the room")
                                                .font(.system(size: 19, weight: .regular))
                                                .foregroundStyle(LuneColor.inkSecondary)
                                        }
                                        Spacer(minLength: 12)
                                        LunePrimaryButton("Join") {
                                            accept(invite)
                                        }
                                        .focused($focus, equals: .invite(invite.roomID))
                                        .luneBusy(isJoining)

                                        LuneSecondaryGlassButton("Decline", minHeight: 56) {
                                            decline(invite)
                                        }
                                        .luneBusy(isJoining)
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 14)
                                    .background(
                                        RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                                            .fill(LuneColor.tone.opacity(0.08))
                                    )
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        codeSlots

                    TextField("Room code", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .submitLabel(.join)
                        .frame(width: 560)
                        .focused($focus, equals: .field)
                        .onChange(of: code) { _, newValue in
                            let sanitized = TogetherCode.sanitizeInput(newValue)
                            if sanitized != newValue { code = sanitized }
                            errorMessage = nil
                        }
                        .onSubmit {
                            if TogetherCode.isComplete(code) { join(code: code) }
                        }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(LuneColor.danger)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 640)
                    }

                    HStack(spacing: 20) {
                        LunePrimaryButton(isJoining ? "Joining…" : "Join", systemImage: "person.2.fill") {
                            join(code: code)
                        }
                        .focused($focus, equals: .join)
                        .luneBusy(isJoining)
                        .disabled(!TogetherCode.isComplete(code) && !isJoining)
                        .opacity(TogetherCode.isComplete(code) ? 1 : 0.5)

                        LuneSecondaryGlassButton("Cancel", minHeight: 60) {
                            dismiss()
                        }
                    }

                    if !joinable.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("In your household")
                                .font(LuneFont.pill)
                                .tracking(1.4)
                                .foregroundStyle(LuneColor.inkSecondary)
                            ForEach(joinable) { room in
                                LuneSecondaryGlassButton(
                                    "\(room.hostDisplayName)’s room · \(TogetherCode.format(room.code)) · \(room.memberCount) watching",
                                    systemImage: room.state == .playing ? "play.fill" : "pause.fill",
                                    minHeight: 60
                                ) {
                                    join(code: room.code)
                                }
                                .focused($focus, equals: .room(room.id))
                            }
                        }
                        .padding(.top, 8)
                    }
                }
                    .frame(width: 820)
                }
                .padding(.vertical, 60)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            joinable = await together.joinableRooms()
        }
        .onAppear {
            Task { @MainActor in
                if let firstInvite = together.invites.first {
                    focus = .invite(firstInvite.roomID)
                } else {
                    focus = .field
                }
            }
        }
    }

    /// Six large slots that fill as the code is typed, shown as `ABC-DEF`.
    private var codeSlots: some View {
        let characters = Array(code)
        return HStack(spacing: 12) {
            ForEach(0 ..< TogetherCode.length, id: \.self) { index in
                if index == 3 {
                    Text("–")
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(LuneColor.inkMuted)
                }
                Text(index < characters.count ? String(characters[index]) : " ")
                    .font(.system(size: 56, weight: .bold))
                    .foregroundStyle(LuneColor.ink)
                    .luneTabular()
                    .frame(width: 76, height: 96)
                    .background(
                        RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous)
                            .fill(LuneColor.tone.opacity(index < characters.count ? 0.14 : 0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous)
                            .strokeBorder(LuneColor.tone.opacity(index == characters.count ? 0.5 : 0.14), lineWidth: index == characters.count ? 2 : 1)
                    )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(code.isEmpty ? "No code entered" : "Code \(TogetherCode.format(code))")
    }

    private func accept(_ invite: TogetherInvite) {
        guard !isJoining else { return }
        isJoining = true
        errorMessage = nil
        Task {
            do {
                let session = try await together.acceptInvite(invite)
                let itemID = session.room.itemID
                dismiss()
                router.showSettings = false
                try? await Task.sleep(for: .milliseconds(450))
                router.play(itemID: itemID, startPositionMs: Int64(session.expectedPositionMS()))
            } catch {
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t join that invite. Try again.")
                isJoining = false
            }
        }
    }

    private func decline(_ invite: TogetherInvite) {
        Task {
            do {
                try await together.declineInvite(invite)
            } catch {
                errorMessage = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t decline that invite.")
            }
        }
    }

    private func join(code raw: String) {
        let normalized = TogetherCode.normalize(raw)
        guard normalized.count == TogetherCode.length, !isJoining else { return }
        isJoining = true
        errorMessage = nil
        Task {
            do {
                let session = try await together.join(code: normalized)
                let itemID = session.room.itemID
                dismiss()
                // Let this cover (and Settings, on tvOS 27) go before the player cover is presented.
                router.showSettings = false
                try? await Task.sleep(for: .milliseconds(450))
                router.play(itemID: itemID, startPositionMs: Int64(session.expectedPositionMS()))
            } catch {
                errorMessage = Self.joinMessage(for: error)
                isJoining = false
            }
        }
    }

    private static func joinMessage(for error: Error) -> String {
        if let status = (error as? LuneAPIError)?.httpStatus, status == 404 {
            return "No room has that code. Check it and try again."
        }
        return WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t join that room. Try again.")
    }
}
