import SwiftUI
import LuneKit
import LuneUI

@main
struct LuneTVApp: App {
    @State private var session: AuthSession
    @State private var router: AppRouter
    @State private var together: WatchTogetherCoordinator
    @State private var notifications: NotificationsStore
    @AppStorage(LuneAppearance.userDefaultsKey) private var appearance: LuneAppearance = .system
    private let artworkLoader: ArtworkLoader

    init() {
        let authSession = AuthSession()
        _session = State(initialValue: authSession)
        let appRouter = AppRouter()
        _router = State(initialValue: appRouter)
        let coordinator = WatchTogetherCoordinator(client: authSession.client)
        _together = State(initialValue: coordinator)
        let notificationsStore = NotificationsStore(client: authSession.client)
        _notifications = State(initialValue: notificationsStore)
        // Leave any Watch Together room and clear notifications while tokens are still valid.
        authSession.willEndServerSession = { [coordinator, notificationsStore, appRouter] in
            await coordinator.resetForAccountChange()
            notificationsStore.resetForAccountChange()
            appRouter.showNotifications = false
        }
        authSession.didSwitchProfile = { [coordinator, notificationsStore, appRouter] in
            await coordinator.resetForAccountChange(leavingRoom: false)
            notificationsStore.resetForAccountChange()
            appRouter.showNotifications = false
            // The next profile's own Continue Watching replaces it.
            await TopShelfSync.shared.clear()
        }
        self.artworkLoader = ArtworkLoader(client: authSession.client)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(router)
                .environment(together)
                .environment(notifications)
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
