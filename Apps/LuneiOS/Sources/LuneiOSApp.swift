import SwiftUI
import UIKit
import LuneKit
import LuneUI

@main
struct LuneiOSApp: App {
    @UIApplicationDelegateAdaptor(LuneAppDelegate.self) private var appDelegate
    @State private var session: AuthSession
    @State private var router: AppRouter
    @State private var notifications: NotificationsStore
    @AppStorage(LuneAppearance.userDefaultsKey) private var appearance: LuneAppearance = .system
    private let artworkLoader: ArtworkLoader

    init() {
        let authSession = AuthSession()
        _session = State(initialValue: authSession)
        _router = State(initialValue: AppRouter())
        let notificationsStore = NotificationsStore(client: authSession.client)
        _notifications = State(initialValue: notificationsStore)
        authSession.willEndServerSession = { [notificationsStore] in
            notificationsStore.resetForAccountChange()
        }
        authSession.didSwitchProfile = { [notificationsStore] in
            notificationsStore.resetForAccountChange()
        }
        self.artworkLoader = ArtworkLoader(client: authSession.client)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // The chrome adds no colour (lune-brand v3, The Artwork Leads Rule): the app tint is
                // the brand accent (Pure White on dark, Daylight Ink on light), never system blue.
                .tint(LuneColor.inkStrong)
                .environment(session)
                .environment(router)
                .environment(notifications)
                // Artwork pipeline invariant (shared with tvOS): decoded, downsampled bitmaps from
                // the RAM + disk cached `ArtworkLoader`, never `UIImage(data:)` in views.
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
                .task {
                    await session.bootstrap()
                }
        }
    }
}

/// Supplies the orientation mask the player asks for (landscape on iPhone while playing).
final class LuneAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { OrientationLock.mask }
    }
}

/// App-wide orientation lock. The player switches iPhone to landscape and restores the default
/// when it closes; iPad always allows every orientation.
@MainActor
enum OrientationLock {
    static var mask: UIInterfaceOrientationMask = defaultMask

    static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }

    /// The interface orientation before playback forced landscape, so closing the player
    /// rotates back instead of leaving the app sideways.
    private static var orientationBeforePlayback: UIInterfaceOrientation?

    static func lockLandscapeForPlayback() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        if orientationBeforePlayback == nil {
            orientationBeforePlayback = windowScenes.first?.effectiveGeometry.interfaceOrientation
        }
        apply(.landscape)
    }

    static func restore() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let previous = orientationBeforePlayback
        orientationBeforePlayback = nil
        // Rotate back to where the user was (portrait unless they were already landscape), then
        // reopen every orientation so the next physical rotation is followed as usual.
        if let previous, previous.isPortrait {
            apply(.portrait)
        }
        apply(defaultMask)
    }

    private static var windowScenes: [UIWindowScene] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    }

    private static func apply(_ newMask: UIInterfaceOrientationMask) {
        mask = newMask
        for windowScene in windowScenes {
            windowScene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: newMask)) { _ in }
        }
    }
}

/// The name this device signs in as (shown in the server's session list and Activity).
enum LuneDevice {
    @MainActor
    static var clientName: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "Lune iPad" : "Lune iPhone"
    }

    @MainActor
    static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }
}
