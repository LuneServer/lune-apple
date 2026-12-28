import SwiftUI
import LuneKit

extension View {
    /// Says why joining from an invite, or declining one, didn't work. `isActive` keeps it to the
    /// screen that is on top.
    func watchTogetherInviteErrorAlert(_ together: WatchTogetherCoordinator, isActive: Bool = true) -> some View {
        alert(
            "That didn’t work",
            isPresented: Binding(
                get: { isActive && together.inviteError != nil },
                set: { if !$0 { together.inviteError = nil } }
            ),
            presenting: together.inviteError
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }
}
