import SwiftUI
import LuneKit
import LuneUI

/// Shown instead of the sign-in screen when someone is signed in but their server doesn't answer.
/// It keeps trying by itself and carries on as soon as the server is back.
struct ServerUnreachableView: View {
    let serverURL: URL

    @Environment(AuthSession.self) private var session
    @State private var isTrying = false

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 38) {
                HStack(spacing: 16) {
                    LuneLockup(markSize: 56, showTagline: false, layout: .horizontal)
                    LuneChip(serverURL.host() ?? serverURL.absoluteString, systemImage: "server.rack", foregroundColor: LuneColor.inkSecondary)
                }
                .zIndex(1)

                LuneSurfaceCard(padding: 52) {
                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Can’t reach your server")
                                .font(LuneFont.onboardingTitle)
                                .tracking(LuneFont.Tracking.onboardingTitle)
                                .foregroundStyle(LuneColor.ink)

                            Text("You’re still signed in. Check that the server is on and this Apple TV is online. Lune keeps trying and carries on by itself.")
                                .font(.system(size: 25, weight: .regular))
                                .foregroundStyle(LuneColor.inkSecondary)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 20) {
                            LunePrimaryButton(isTrying ? "Trying…" : "Try again", systemImage: "arrow.clockwise") {
                                tryAgain()
                            }
                            LuneSecondaryGlassButton("Use a different server", systemImage: "server.rack", minHeight: 60) {
                                session.leaveUnreachableServer()
                            }
                        }
                        .padding(.top, 8)
                    }
                    .frame(width: 860, alignment: .leading)
                }
            }
            .padding(60)
        }
        .task { await session.waitForServer() }
    }

    private func tryAgain() {
        guard !isTrying else { return }
        isTrying = true
        Task {
            await session.retryConnection()
            isTrying = false
        }
    }
}
