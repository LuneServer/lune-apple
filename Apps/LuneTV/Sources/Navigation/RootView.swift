import SwiftUI
import UIKit
import LuneKit
import LuneUI

// MARK: - Root View

public struct RootView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router

    @State private var showPasswordLogin = false

    public init() {}

    public var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            switch session.state {
            case .loading:
                loadingView

            case .disconnected:
                ServerConnectView()

            case let .unreachable(serverURL):
                ServerUnreachableView(serverURL: serverURL)

            case let .airlockPairing(prompt):
                AirlockPairingView(prompt: prompt)
                    .id(prompt.reason)

            case let .airlockPendingApproval(serverURL):
                AirlockPendingApprovalView(serverURL: serverURL)

            case let .needsSetup(info):
                NeedsSetupView(systemInfo: info)

            case let .signedOut(info):
                if showPasswordLogin {
                    PasswordLoginView(
                        systemInfo: info,
                        onBackToPairing: { showPasswordLogin = false }
                    )
                } else {
                    DevicePairingView(
                        pairing: nil,
                        systemInfo: info,
                        onUsePassword: { showPasswordLogin = true }
                    )
                }

            case let .pairing(pairing, info):
                if showPasswordLogin {
                    PasswordLoginView(
                        systemInfo: info,
                        onBackToPairing: { showPasswordLogin = false }
                    )
                } else {
                    DevicePairingView(
                        pairing: pairing,
                        systemInfo: info,
                        onUsePassword: {
                            session.cancelDevicePolling()
                            showPasswordLogin = true
                        }
                    )
                }

            case let .totpEnrollmentRequired(user):
                TOTPEnrollmentNoticeView(user: user)

            case let .signedIn(user):
                SignedInShellView(user: user)
                    .id(user.id)
            }
        }
        .onChange(of: session.state) { _, newState in
            switch newState {
            case .signedIn:
                showPasswordLogin = false
            case .disconnected:
                showPasswordLogin = false
                Task { await TopShelfSync.shared.clear() }
            case .signedOut, .needsSetup:
                Task { await TopShelfSync.shared.clear() }
            case .airlockPairing, .airlockPendingApproval:
                showPasswordLogin = false
                Task { await TopShelfSync.shared.clear() }
            case .loading, .unreachable, .pairing, .totpEnrollmentRequired:
                break
            }
        }
    }

    private var loadingView: some View {
        ZStack {
            OnboardingAmbientBackground()
            VStack(spacing: 36) {
                LuneLockup(markSize: 80, showTagline: true, layout: .stacked)
                ProgressView()
                    .tint(LuneColor.inkSecondary)
            }
        }
    }
}

// MARK: - Signed-In Tab Shell

private enum AppTab: Hashable {
    case profile
    case home
    case library(String)
    case collections
    case myList
    case requests
    case search
    case notifications
    case settings
}

private struct SignedInShellView: View {
    let user: UserDTO

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together
    @Environment(NotificationsStore.self) private var notifications
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: AppTab
    @State private var tabResetTokens: [AppTab: Int] = [:]
    @State private var homeDeepLinkDestination: AppDestination?
    @State private var libraries: [LibraryDTO] = []
    @State private var initialHomeData: HomeInitialData?
    @State private var isReady = false
    /// The active profile's uploaded avatar, rendered for the sidebar (nil: bundled icon).
    @State private var profileTabAvatar: UIImage?
    @Environment(\.luneArtworkFetcher) private var artworkFetcher
    @FocusState private var isHomeContentFocused: Bool
    /// The screen-lit room behind every tab: screens publish their picture into it.
    @State private var ambient = LuneAmbientFocus()

    #if DEBUG
    @State private var didApplyDebugLibraryTab = false
    #endif

    init(user: UserDTO) {
        self.user = user
        #if DEBUG
        _selectedTab = State(initialValue: Self.initialDebugTab() ?? .home)
        #else
        _selectedTab = State(initialValue: .home)
        #endif
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { newTab in
                // Always return Home to its root when clicking Home (even from a pushed media page),
                // and pop any other tab to root when re-selecting the already active tab.
                if newTab == .home || newTab == selectedTab {
                    tabResetTokens[newTab, default: 0] &+= 1
                }
                // Picking Home always means "back to the start", so it refreshes even
                // from a page pushed inside Home; other tabs refresh only when switched to.
                if newTab != selectedTab || newTab == .home {
                    router.refreshIfStale(minimumInterval: Self.tabSwitchRefreshInterval)
                }
                selectedTab = newTab
            }
        )
    }

    var body: some View {
        @Bindable var bindableRouter = router

        Group {
            if isReady {
                signedInTabView
            } else {
                ZStack {
                    OnboardingAmbientBackground()
                    VStack(spacing: 36) {
                        LuneLockup(markSize: 80, showTagline: true, layout: .stacked)
                        ProgressView()
                            .tint(LuneColor.inkSecondary)
                    }
                }
            }
        }
        .fullScreenCover(item: $bindableRouter.activePlayback) { request in
            // Playback is always Cinema-Dark, whatever the app appearance (like lune-web's TheaterPlayer).
            LunePlayerView(request: request)
                .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: profileSwitcherPresented(whileSettings: false)) {
            ProfileSwitcherView()
        }
        // tvOS 27+: Settings opens from the sidebar footer as a full-screen page (Menu closes it).
        .fullScreenCover(isPresented: $bindableRouter.showSettings) {
            SettingsView(user: session.currentUser ?? user)
                // Only one cover can be up per presenter, so Settings' "Switch Profile" presents
                // the switcher on top of Settings rather than from the shell.
                .fullScreenCover(isPresented: profileSwitcherPresented(whileSettings: true)) {
                    ProfileSwitcherView()
                }
        }
        // tvOS 27+: Notifications opens from the sidebar footer as a full-screen page (Menu closes it).
        .fullScreenCover(isPresented: $bindableRouter.showNotifications) {
            NotificationsView(
                libraries: libraries,
                onNavigate: handleNotificationRoute,
                onAcceptTogetherInvite: acceptTogetherInvite
            )
        }
        .onChange(of: session.collectionsEnabled) { _, enabled in
            if !enabled && selectedTab == .collections {
                selectedTab = .home
            }
        }
        .onChange(of: session.canAccessRequests) { _, canAccess in
            if !canAccess && selectedTab == .requests {
                selectedTab = .home
            }
        }
        .onChange(of: session.notificationsEnabled) { _, enabled in
            if !enabled {
                router.showNotifications = false
                if selectedTab == .notifications {
                    selectedTab = .home
                }
            }
        }
        .onChange(of: isReady) { _, ready in
            if ready {
                consumePendingDeepLinkIfReady()
            }
        }
        // A Watch Together room this session was still in (the app was quit mid-room): offer it.
        .task(id: isReady) {
            guard isReady else { return }
            await together.checkForExistingRoom(enabled: session.systemInfo?.watchTogetherEnabled == true)
        }
        .alert(
            "Rejoin Watch Together?",
            isPresented: Binding(
                get: { together.pendingRejoin != nil && router.activePlayback == nil },
                set: { if !$0 { together.pendingRejoin = nil } }
            ),
            presenting: together.pendingRejoin
        ) { pending in
            Button("Rejoin") {
                rejoinTogether(pending)
            }
            Button("Leave room", role: .destructive) {
                Task { await together.declineRejoin(pending) }
            }
        } message: { pending in
            let others = pending.room.members.filter { $0.id != pending.memberID }.map(\.displayName)
            if others.isEmpty {
                Text("You’re still in room \(TogetherCode.format(pending.room.code)).")
            } else {
                Text("You’re still in room \(TogetherCode.format(pending.room.code)) with \(WatchTogetherCoordinator.formatNames(others)).")
            }
        }
        .alert(
            "Watch Together Invite",
            isPresented: Binding(
                get: {
                    together.incomingInvite != nil
                        && together.pendingRejoin == nil
                        && router.activePlayback == nil
                },
                set: { if !$0 { together.incomingInvite = nil } }
            ),
            presenting: together.incomingInvite
        ) { invite in
            Button("Join") {
                Task { await acceptTogetherInvite(invite) }
            }
            Button("Decline", role: .destructive) {
                Task { await together.answerDecline(invite) }
            }
            Button("Later", role: .cancel) {
                together.incomingInvite = nil
            }
        } message: { invite in
            let title = together.itemTitle(for: invite)
            let stateText = invite.state == .lobby ? "Waiting to start" : "Already watching"
            Text("\(invite.fromDisplayName) invited you to watch \(title). \(stateText).")
        }
        .appNotices(router)
        .watchTogetherInviteErrorAlert(together, isActive: !router.showNotifications && router.activePlayback == nil)
        .onChange(of: router.pendingDeepLink) { _, _ in
            consumePendingDeepLinkIfReady()
        }
        .task(id: router.libraryRefreshEpoch) {
            await loadLibraries()
        }
        .task(id: (session.currentUser ?? user).avatarURL) {
            let path = (session.currentUser ?? user).avatarURL
            guard let path, !path.isEmpty else {
                profileTabAvatar = nil
                return
            }
            let data = await artworkFetcher(path)
            guard !Task.isCancelled else { return }
            profileTabAvatar = data.flatMap(UIImage.init(data:)).map(ProfileTabAvatar.circle)
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // tvOS keeps the app suspended for days; coming back to it must refetch
            // libraries, Continue Watching and Recently Added rather than show the old data.
            guard isReady, newPhase == .active, oldPhase != .active else { return }
            router.refreshIfStale(minimumInterval: Self.foregroundRefreshInterval)
            Task {
                await together.refreshInvites(
                    enabled: session.systemInfo?.watchTogetherEnabled == true,
                    notifyNew: false,
                    isPlaying: router.activePlayback != nil
                )
                await notifications.refresh(enabled: session.notificationsEnabled)
            }
        }
        .task(id: notificationsLoadKey) {
            guard isReady else { return }
            await notifications.refresh(enabled: session.notificationsEnabled)
        }
        .task(id: liveEventsTaskKey) {
            guard liveEventsTaskKey != "inactive" else { return }
            for await event in session.client.eventStream() {
                guard !Task.isCancelled else { break }
                if event.type == ServerEvent.togetherInvites {
                    await together.refreshInvites(
                        enabled: session.systemInfo?.watchTogetherEnabled == true,
                        notifyNew: true,
                        isPlaying: router.activePlayback != nil
                    )
                    continue
                }
                if event.type == ServerEvent.userNotifications {
                    await notifications.refresh(enabled: session.notificationsEnabled)
                    continue
                }
                // Skip catalog churn behind the player; refresh resumes on exit/foreground.
                guard router.activePlayback == nil else { continue }
                // A short minimum interval deduplicates our own echoed mutations and coalesces
                // back-to-back scan events while still updating the screen immediately.
                router.refreshIfStale(minimumInterval: Self.liveEventRefreshInterval)
            }
        }
    }

    private var signedInTabView: some View {
        let activeUser = session.currentUser ?? user
        return TabView(selection: tabSelection) {
            primaryTabs
            librariesTabSection
            discoverTabSection
            legacyFooterTabSection(activeUser: activeUser)
        }
        .tabViewStyle(.sidebarAdaptable)
        .modifier(SidebarFooter(
            name: activeUser.displayName,
            avatar: profileAvatarImage(for: activeUser),
            showNotifications: showNotificationsEntry,
            unreadNotificationsCount: totalNotificationsBadge,
            onNotifications: { router.showNotifications = true },
            onSettings: { router.showSettings = true },
            onProfile: { router.showProfileSwitcher = true }
        ))
        // One wash behind the whole TabView, so the sidebar glass takes its colour too. Covers
        // (Settings, the player) sit outside it: playback is always cinema-dark.
        .background {
            LuneAmbientWash(focus: ambient)
        }
        .environment(ambient)
        .task {
            // Land launch focus on the hero's Play/Resume CTA instead of the sidebar.
            // One run loop after the shell appears, so the hero button exists.
            guard selectedTab == .home else { return }
            try? await Task.sleep(for: .milliseconds(150))
            isHomeContentFocused = true
        }
    }

    @TabContentBuilder<AppTab>
    private var primaryTabs: some TabContent<AppTab> {
        Tab("Home", systemImage: "house", value: AppTab.home) {
            LuneTabNavigationStack(
                isHomeTab: true,
                resetToken: tabResetTokens[.home, default: 0],
                deepLinkDestination: $homeDeepLinkDestination,
                onBackToHome: backToHome
            ) {
                HomeView(
                    libraries: libraries,
                    initialData: initialHomeData,
                    heroFocus: $isHomeContentFocused
                )
            }
        }

        Tab(value: AppTab.search, role: .search) {
            LuneTabNavigationStack(
                isHomeTab: false,
                isSearchTab: true,
                resetToken: tabResetTokens[.search, default: 0],
                onBackToHome: backToHome
            ) {
                SearchView()
            }
        }

        Tab("My List", systemImage: "bookmark", value: AppTab.myList) {
            LuneTabNavigationStack(
                isHomeTab: false,
                resetToken: tabResetTokens[.myList, default: 0],
                onBackToHome: backToHome
            ) {
                MyListView()
            }
        }
    }

    @TabContentBuilder<AppTab>
    private var librariesTabSection: some TabContent<AppTab> {
        if !libraries.isEmpty || session.collectionsEnabled {
            TabSection("Libraries") {
                ForEach(libraries) { library in
                    let tab = AppTab.library(library.id)
                    Tab(
                        library.name,
                        systemImage: LuneShellFormat.libraryIcon(for: library.kind),
                        value: tab
                    ) {
                        LuneTabNavigationStack(
                            isHomeTab: false,
                            resetToken: tabResetTokens[tab, default: 0],
                            onBackToHome: backToHome
                        ) {
                            LibraryBrowseView(library: library)
                        }
                    }
                }

                if session.collectionsEnabled {
                    Tab("Collections", systemImage: LuneShellFormat.collectionsIcon, value: AppTab.collections) {
                        LuneTabNavigationStack(
                            isHomeTab: false,
                            resetToken: tabResetTokens[.collections, default: 0],
                            onBackToHome: backToHome
                        ) {
                            CollectionsView()
                        }
                    }
                }
            }
        }
    }

    @TabContentBuilder<AppTab>
    private var discoverTabSection: some TabContent<AppTab> {
        if session.canAccessRequests {
            TabSection("Discover") {
                Tab("Requests", systemImage: "plus.rectangle.on.folder", value: AppTab.requests) {
                    LuneTabNavigationStack(
                        isHomeTab: false,
                        resetToken: tabResetTokens[.requests, default: 0],
                        onBackToHome: backToHome
                    ) {
                        RequestsView()
                    }
                }
            }
        }
    }

    // tvOS 26 has no sidebar footer: Notifications, Settings, and the profile are
    // the last tabs, in a group of their own. On tvOS 27+ they live in `SidebarFooter`.
    @TabContentBuilder<AppTab>
    private func legacyFooterTabSection(activeUser: UserDTO) -> some TabContent<AppTab> {
        if !Self.hasSidebarFooter {
            TabSection {
                if showNotificationsEntry {
                    Tab(
                        totalNotificationsBadge > 0
                            ? "Notifications (\(NotificationsFormat.badgeLabel(for: totalNotificationsBadge)))"
                            : "Notifications",
                        systemImage: totalNotificationsBadge > 0 ? "bell.badge" : "bell",
                        value: AppTab.notifications
                    ) {
                        LuneTabNavigationStack(
                            isHomeTab: false,
                            resetToken: tabResetTokens[.notifications, default: 0],
                            onBackToHome: backToHome
                        ) {
                            NotificationsView(
                                libraries: libraries,
                                onNavigate: handleNotificationRoute,
                                onAcceptTogetherInvite: acceptTogetherInvite
                            )
                        }
                    }
                }

                Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                    LuneTabNavigationStack(
                        isHomeTab: false,
                        resetToken: tabResetTokens[.settings, default: 0],
                        onBackToHome: backToHome
                    ) {
                        SettingsView(user: user)
                    }
                }

                Tab(value: AppTab.profile) {
                    ProfileSwitcherView(
                        isEmbeddedInTab: true,
                        onSwitched: { selectedTab = .home }
                    )
                } label: {
                    Label {
                        Text(activeUser.displayName)
                    } icon: {
                        Image(uiImage: profileAvatarImage(for: activeUser))
                    }
                }
            } header: {
                // A blank header: an empty or zero-height one collapses and adds no gap.
                Text(verbatim: " ").accessibilityHidden(true)
            }
        }
    }

    private var liveEventsTaskKey: String {
        guard isReady, scenePhase == .active else {
            return "inactive"
        }
        return (session.currentUser ?? user).id
    }

    private var notificationsLoadKey: String {
        "\(isReady)-\((session.currentUser ?? user).id)-\(session.notificationsEnabled)"
    }

    private var showNotificationsEntry: Bool {
        guard session.notificationsEnabled else { return false }
        return notifications.isSupported || (session.systemInfo?.watchTogetherEnabled == true && !together.invites.isEmpty)
    }

    private var totalNotificationsBadge: Int {
        let inviteCount = session.systemInfo?.watchTogetherEnabled == true ? together.invites.count : 0
        return notifications.unreadCount + inviteCount
    }

    /// The profile switcher is presented by the shell, or by the Settings cover while that is up.
    private func profileSwitcherPresented(whileSettings: Bool) -> Binding<Bool> {
        Binding(
            get: { router.showProfileSwitcher && router.showSettings == whileSettings },
            set: { router.showProfileSwitcher = $0 }
        )
    }

    /// tvOS 27 pins the active profile to the bottom of the sidebar (`tabViewSidebarFooter`),
    /// apart from navigation; earlier versions list it as the last tab.
    private static var hasSidebarFooter: Bool {
        if #available(tvOS 27.0, *) { return true }
        return false
    }

    private func profileAvatarImage(for user: UserDTO) -> UIImage {
        profileTabAvatar ?? ProfileTabAvatar.bundled(user.avatarIcon)
    }

    /// Coming back from the background (or the screen saver) refreshes after this long.
    private static let foregroundRefreshInterval: TimeInterval = 5
    /// Switching tabs refreshes at most this often, so flicking through tabs stays cheap.
    private static let tabSwitchRefreshInterval: TimeInterval = 30
    /// Live SSE events coalesce within this window and skip echoes of our own mutations.
    private static let liveEventRefreshInterval: TimeInterval = 2

    private func backToHome() {
        tabResetTokens[.home, default: 0] &+= 1
        selectedTab = .home
    }

    private func rejoinTogether(_ pending: TogetherRoomResponse) {
        let membership = together.adopt(pending)
        selectedTab = .home
        router.play(itemID: pending.room.itemID, startPositionMs: Int64(membership.expectedPositionMS()))
    }

    private func acceptTogetherInvite(_ invite: TogetherInvite) async {
        guard let membership = await together.answerJoin(invite) else { return }
        router.showNotifications = false
        router.showSettings = false
        router.showProfileSwitcher = false
        selectedTab = .home
        router.play(itemID: membership.room.itemID, startPositionMs: Int64(membership.expectedPositionMS()))
    }

    private func handleNotificationRoute(_ route: NotificationRoute) {
        router.showNotifications = false
        switch route {
        case .requests:
            if session.canAccessRequests {
                selectedTab = .requests
            }
        case .myList:
            selectedTab = .myList
        case .collections:
            if session.collectionsEnabled {
                selectedTab = .collections
            }
        case let .library(id):
            if libraries.contains(where: { $0.id == id }) {
                selectedTab = .library(id)
            }
        case .item, .series:
            selectedTab = .home
            homeDeepLinkDestination = route.homeDestination
        case .collection:
            if session.collectionsEnabled {
                selectedTab = .home
                homeDeepLinkDestination = route.homeDestination
            }
        }
    }

    private func consumePendingDeepLinkIfReady() {
        guard isReady, let link = router.pendingDeepLink else { return }
        router.pendingDeepLink = nil
        router.showNotifications = false
        router.showSettings = false
        router.showProfileSwitcher = false
        switch link {
        case let .play(id):
            selectedTab = .home
            router.play(itemID: id, startPositionMs: nil)
        case let .item(id):
            router.activePlayback = nil
            selectedTab = .home
            homeDeepLinkDestination = .item(id: id)
        }
    }

    private func loadLibraries() async {
        if !isReady {
            let preloaded = await HomeFeed.preload(client: session.client)
            libraries = preloaded.libraries ?? []
            initialHomeData = preloaded
            await syncTopShelf(continueItems: preloaded.continueItems, nextUpItems: preloaded.nextUpItems)
            #if DEBUG
            if !didApplyDebugLibraryTab, let arg = Self.debugTabArgument() {
                didApplyDebugLibraryTab = true
                if let match = libraries.first(where: {
                    $0.kind.lowercased() == arg || $0.name.lowercased() == arg
                }) {
                    selectedTab = .library(match.id)
                }
            }
            #endif
            isReady = true
            return
        }

        do {
            async let librariesTask = session.client.libraries()
            async let infoTask: Void = session.refreshSystemInfo()
            let (fetched, _) = try await (librariesTask, infoTask)
            libraries = fetched
        } catch {
            // Keep previously loaded libraries if refresh fails transiently.
        }

        // When HomeView isn't active (e.g. playback finished from a Library or Search tab),
        // keep Top Shelf's Continue Watching snapshot fresh here too.
        if selectedTab != .home {
            async let fetchedContinue = try? await session.client.continueWatching(limit: TopShelfConstants.maxItemsPerSection)
            async let fetchedNextUp = try? await session.client.nextUp(limit: TopShelfConstants.maxItemsPerSection)
            await syncTopShelf(continueItems: await fetchedContinue, nextUpItems: await fetchedNextUp)
        }
    }

    /// Updates the Top Shelf, or leaves it as it is when either list couldn't be fetched.
    private func syncTopShelf(continueItems: [ContinueWatchingItemDTO]?, nextUpItems: [NextUpItemDTO]?) async {
        guard let continueItems, let nextUpItems else { return }
        await TopShelfSync.shared.sync(
            continueItems: continueItems,
            nextUpItems: nextUpItems,
            combineNextUp: (session.currentUser ?? user).preferences.combineNextUp,
            fetchArtwork: artworkFetcher
        )
    }

    #if DEBUG
    private static func debugTabArgument() -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-luneTab"), args.indices.contains(idx + 1) else {
            return nil
        }
        return args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func initialDebugTab() -> AppTab? {
        guard let arg = debugTabArgument() else { return nil }
        switch arg {
        case "profile": return .profile
        case "home": return .home
        case "collections": return .collections
        case "mylist", "my-list": return .myList
        case "requests": return .requests
        case "search": return .search
        case "notifications": return Self.hasSidebarFooter ? nil : .notifications
        case "settings": return Self.hasSidebarFooter ? nil : .settings
        default: return nil
        }
    }
    #endif
}

// MARK: - Per-Tab NavigationStack with Shared Destination Routing

private struct LuneTabNavigationStack<Content: View>: View {
    let isHomeTab: Bool
    var isSearchTab: Bool = false
    let resetToken: Int
    var deepLinkDestination: Binding<AppDestination?> = .constant(nil)
    let onBackToHome: () -> Void

    /// Typed (every push is an `AppDestination`) so `luneNavigate` can see what's already open.
    @State private var path: [AppDestination] = []
    @ViewBuilder let content: () -> Content

    private var exitCommandHandler: (() -> Void)? {
        if !path.isEmpty {
            return { path.removeLast() }
        }
        if !isHomeTab {
            return onBackToHome
        }
        return nil
    }

    private func navigate(to destination: AppDestination) {
        // Already open further back (series → episode → its series breadcrumb): go back to
        // it instead of stacking another copy that takes an extra Menu press per loop.
        if let index = path.lastIndex(of: destination) {
            path.removeSubrange((index + 1)...)
            return
        }
        if isSearchTab && path.isEmpty {
            // Pushing a `.toolbar(.hidden, for: .tabBar)` destination from the `.searchable`
            // root widens the container mid-transition, visibly stretching the search bar
            // divider and content underneath during the crossfade.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                path.append(destination)
            }
        } else {
            path.append(destination)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            content()
                .onExitCommand(perform: exitCommandHandler)
                .environment(\.luneNavigate, navigate(to:))
                .navigationDestination(for: AppDestination.self) { destination in
                    destinationView(for: destination)
                        .environment(\.luneNavigate, navigate(to:))
                }
        }
        .onChange(of: resetToken) { _, _ in
            if !path.isEmpty {
                path = []
            }
        }
        .onChange(of: deepLinkDestination.wrappedValue, initial: true) { _, destination in
            guard let destination else { return }
            path = [destination]
            deepLinkDestination.wrappedValue = nil
        }
        .environment(\.luneNavigate, navigate(to:))
    }

    @ViewBuilder
    private func destinationView(for destination: AppDestination) -> some View {
        switch destination {
        case let .item(id):
            ItemDetailView(itemID: id)
        case let .series(libraryID, title):
            SeriesDetailView(libraryID: libraryID, seriesTitle: title)
        case let .discover(kind, value):
            DiscoverView(kind: kind, value: value)
        case let .recent(libraryID, name):
            RecentLibraryView(libraryID: libraryID, libraryName: name)
        case let .collection(id):
            CollectionDetailView(collectionID: id)
        case let .library(library):
            LibraryBrowseView(library: library)
        case .myList:
            MyListView()
        case .collections:
            CollectionsView()
        }
    }
}

// MARK: - Needs Setup & TOTP Enrollment Notices

private struct NeedsSetupView: View {
    let systemInfo: SystemInfo

    @Environment(AuthSession.self) private var session
    @State private var isChecking = false

    private var setupURLString: String {
        session.pairingOriginURL?.absoluteString ?? session.serverURL?.absoluteString ?? ""
    }

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 40) {
                LuneLockup(markSize: 64, showTagline: true, layout: .stacked)
                    .zIndex(1)

                LuneSurfaceCard(padding: 48) {
                    HStack(spacing: 56) {
                        if let qrImage = QRCodeGenerator.makeImage(from: setupURLString, size: 260) {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 240, height: 240)
                                .padding(18)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 20) {
                            Text("Finish server setup in a browser")
                                .font(LuneFont.onboardingTitle)
                                .tracking(LuneFont.Tracking.onboardingTitle)
                                .foregroundStyle(LuneColor.ink)

                            Text("This Lune server hasn't created its administrator account yet. Open the address below on your phone or computer to complete setup.")
                                .font(LuneFont.body)
                                .foregroundStyle(LuneColor.inkSecondary)
                                .lineSpacing(5)
                                .frame(maxWidth: 620, alignment: .leading)

                            if !setupURLString.isEmpty {
                                Text(setupURLString)
                                    .font(.system(size: 24, weight: .medium, design: .monospaced))
                                    .foregroundStyle(LuneColor.ink)
                                    .padding(.top, 4)
                            }

                            GlassEffectContainer(spacing: 20) {
                                HStack(spacing: 20) {
                                    LunePrimaryButton(
                                        isChecking ? "Checking…" : "Check again",
                                        systemImage: "arrow.clockwise"
                                    ) {
                                        Task {
                                            isChecking = true
                                            await session.bootstrap()
                                            isChecking = false
                                        }
                                    }
                                    .disabled(isChecking)

                                    LuneSecondaryGlassButton("Switch server", systemImage: "server.rack", minHeight: 60) {
                                        Task {
                                            await session.signOut(disconnectServer: true)
                                        }
                                    }
                                }
                            }
                            .padding(.top, 12)
                        }
                    }
                }
                .frame(maxWidth: 1120)
            }
            .padding(60)
        }
    }
}

private struct TOTPEnrollmentNoticeView: View {
    let user: UserDTO

    @Environment(AuthSession.self) private var session
    @State private var isChecking = false
    @State private var errorMessage: String?

    private var webURLString: String {
        session.pairingOriginURL?.absoluteString ?? session.serverURL?.absoluteString ?? ""
    }

    var body: some View {
        ZStack {
            OnboardingAmbientBackground()

            VStack(spacing: 40) {
                LuneLockup(markSize: 64, showTagline: false, layout: .horizontal)
                    .zIndex(1)

                LuneSurfaceCard(padding: 48) {
                    HStack(spacing: 56) {
                        if let qrImage = QRCodeGenerator.makeImage(from: webURLString, size: 260) {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 240, height: 240)
                                .padding(18)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 20) {
                            Text("Enable 2FA for \(user.displayName)")
                                .font(LuneFont.onboardingTitle)
                                .tracking(LuneFont.Tracking.onboardingTitle)
                                .foregroundStyle(LuneColor.ink)

                            Text("Your server administrator requires two-factor authentication before signing in on Apple TV. Scan the QR code or open Lune in a browser to enroll your authenticator app.")
                                .font(LuneFont.body)
                                .foregroundStyle(LuneColor.inkSecondary)
                                .lineSpacing(5)
                                .frame(maxWidth: 620, alignment: .leading)

                            if !webURLString.isEmpty {
                                Text(webURLString)
                                    .font(.system(size: 24, weight: .medium, design: .monospaced))
                                    .foregroundStyle(LuneColor.ink)
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(LuneColor.danger)
                            }

                            GlassEffectContainer(spacing: 20) {
                                HStack(spacing: 20) {
                                    LunePrimaryButton(
                                        isChecking ? "Checking…" : "I've enrolled 2FA",
                                        systemImage: "checkmark.shield"
                                    ) {
                                        Task {
                                            isChecking = true
                                            errorMessage = nil
                                            do {
                                                try await session.refreshUser()
                                            } catch {
                                                errorMessage = error.plainMessage
                                            }
                                            isChecking = false
                                        }
                                    }
                                    .disabled(isChecking)

                                    LuneSecondaryGlassButton("Sign out", systemImage: "rectangle.portrait.and.arrow.right", minHeight: 60) {
                                        Task {
                                            await session.signOut()
                                        }
                                    }
                                }
                            }
                            .padding(.top, 8)
                        }
                    }
                }
                .frame(maxWidth: 1120)
            }
            .padding(60)
        }
    }
}

// MARK: - Sidebar Profile Avatar

/// Renders a profile avatar as a small circular image for the sidebar's Profile tab. Tab labels
/// draw their icon as a template (a flat glyph) unless the image is marked `.alwaysOriginal`.
enum ProfileTabAvatar {
    static let pointSize: CGFloat = 36

    static func bundled(_ avatarIcon: String?) -> UIImage {
        guard let image = UIImage(named: ProfileIcon.assetName(for: avatarIcon)) else {
            return UIImage(systemName: ProfileIcon.navSymbol(for: avatarIcon)) ?? UIImage()
        }
        return circle(image)
    }

    static func circle(_ image: UIImage) -> UIImage {
        let size = CGSize(width: pointSize, height: pointSize)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 2
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(ovalIn: rect).addClip()
            // Aspect-fill into the circle.
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(
                x: (size.width - drawSize.width) / 2,
                y: (size.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            ))
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }
}

/// On tvOS 27+, the bottom of the sidebar (below the system separator): Settings, then the active
/// profile (avatar and name) with the Notifications bell button beside it when enabled.
private struct SidebarFooter: ViewModifier {
    let name: String
    let avatar: UIImage
    let showNotifications: Bool
    let unreadNotificationsCount: Int
    let onNotifications: () -> Void
    let onSettings: () -> Void
    let onProfile: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var badgeInk: Color {
        colorScheme == .dark ? LuneColor.onAccent : Color.white
    }

    func body(content: Content) -> some View {
        if #available(tvOS 27.0, *) {
            content.tabViewSidebarFooter {
                VStack(alignment: .leading, spacing: 10) {
                    Button(action: onSettings) {
                        Label("Settings", systemImage: "gearshape")
                    }

                    if showNotifications {
                        HStack(spacing: 12) {
                            Button(action: onProfile) {
                                Label {
                                    Text(name)
                                        .lineLimit(1)
                                } icon: {
                                    Image(uiImage: avatar)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            Button(action: onNotifications) {
                                Image(systemName: "bell")
                                    .font(.system(size: 26, weight: .medium))
                                    .overlay(alignment: .topTrailing) {
                                        if unreadNotificationsCount > 0 {
                                            Text(NotificationsFormat.badgeLabel(for: unreadNotificationsCount))
                                                .font(.system(size: 13, weight: .bold))
                                                .luneTabular()
                                                .foregroundStyle(badgeInk)
                                                .padding(.horizontal, 5)
                                                .frame(minWidth: 20, minHeight: 20)
                                                .background(LuneColor.telemetry, in: Capsule())
                                                .offset(x: 8, y: -7)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                    .frame(width: 48, height: ProfileTabAvatar.pointSize)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityLabel(
                                unreadNotificationsCount > 0
                                    ? "Notifications, \(unreadNotificationsCount) unread"
                                    : "Notifications"
                            )
                        }
                        .padding(.trailing, 14)
                    } else {
                        Button(action: onProfile) {
                            Label {
                                Text(name)
                            } icon: {
                                Image(uiImage: avatar)
                            }
                        }
                    }
                }
            }
        } else {
            content
        }
    }
}
