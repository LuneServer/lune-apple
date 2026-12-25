import SwiftUI
import LuneKit
import LuneUI

/// What a room sees when its film has ended and nothing plays next. Nobody is dropped out: they
/// stay together until someone leaves, or the room moves on to another title.
struct WatchTogetherEndView: View {
    let session: WatchTogetherSession
    /// "Play S1 E3" when there is a next episode this member could start.
    let nextEpisodeLabel: String?
    let onPlayNext: () -> Void
    let onLeave: () -> Void

    @FocusState private var focus: Focus?

    private enum Focus: Hashable {
        case playNext
        case leave
    }

    private var offersNext: Bool { nextEpisodeLabel != nil && session.canControl }

    private var message: String {
        let others = session.room.members.filter { $0.id != session.memberID }.map(\.displayName)
        return others.isEmpty
            ? "Nobody else is in the room."
            : "You’re still in the room with \(TogetherText.names(others))."
    }

    var body: some View {
        LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 48) {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("That’s the end")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(message)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 18) {
                    if offersNext, let nextEpisodeLabel {
                        LunePrimaryButton(nextEpisodeLabel, systemImage: "play", action: onPlayNext)
                            .focused($focus, equals: .playNext)
                    }
                    LuneSecondaryGlassButton(
                        "Leave room",
                        systemImage: "rectangle.portrait.and.arrow.right",
                        minHeight: 60,
                        action: onLeave
                    )
                    .focused($focus, equals: .leave)
                }
            }
            .frame(width: 640, alignment: .leading)
        }
        .focusSection()
        .onAppear {
            let target: Focus = offersNext ? .playNext : .leave
            Task { @MainActor in focus = target }
        }
    }
}
