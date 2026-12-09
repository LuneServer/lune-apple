import SwiftUI
import LuneKit
import LuneUI

@main
struct LuneTVApp: App {
    @State private var session: AuthSession
    @State private var router: AppRouter
    @State private var together: WatchTogetherCoordinator
    @AppStorage(LuneAppearance.userDefaultsKey) private var appearance: LuneAppearance = .system
    private let artworkLoader: ArtworkLoader

    init() {
        let authSession = AuthSession()
        _session = State(initialValue: authSession)
        _router = State(initialValue: AppRouter())
        let coordinator = WatchTogetherCoordinator(client: authSession.client)
        _together = State(initialValue: coordinator)
        // Leave any Watch Together room while this session's tokens are still valid.
        authSession.willEndServerSession = { [coordinator] in
            await coordinator.resetForAccountChange()
        }
        self.artworkLoader = ArtworkLoader(client: authSession.client)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(router)
                .environment(together)
                .environment(\.luneArtworkProvider, artworkLoader)
                .environment(\.luneArtworkFetcher) { [artworkLoader] path in
                    try? await artworkLoader.loadData(for: path)
                }
                .onAppear {
                    appearance.apply()
                }
                .onChange(of: appearance) { _, newValue in
                    newValue.apply()
                }
                .onOpenURL { url in
                    router.handleDeepLink(url)
                }
                .task {
                    await session.bootstrap()
                }
        }
    }
}
