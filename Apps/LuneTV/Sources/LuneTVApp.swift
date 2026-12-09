import SwiftUI
import LuneKit
import LuneUI

@main
struct LuneTVApp: App {
    @State private var session: AuthSession
    @State private var router: AppRouter
    @AppStorage(LuneAppearance.userDefaultsKey) private var appearance: LuneAppearance = .system
    private let artworkLoader: ArtworkLoader

    init() {
        let authSession = AuthSession()
        _session = State(initialValue: authSession)
        _router = State(initialValue: AppRouter())
        self.artworkLoader = ArtworkLoader(client: authSession.client)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(router)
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
