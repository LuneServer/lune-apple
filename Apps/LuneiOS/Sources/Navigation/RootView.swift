import SwiftUI
import UIKit
import LuneKit
import LuneUI

// MARK: - Root View

struct RootView: View {
    @Environment(AuthSession.self) private var session

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            switch session.state {
            case .loading:
                LaunchView()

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
                ServerNoticeView(kind: .needsSetup, systemInfo: info)

            case let .signedOut(info):
                SignInView(systemInfo: info)

            case let .pairing(_, info):
                // iOS signs in with a password; a pairing left over from another flow is dropped.
                SignInView(systemInfo: info)
                    .task { session.cancelDevicePolling() }

            case let .totpEnrollmentRequired(user):
                ServerNoticeView(kind: .totpEnrollment(user), systemInfo: session.systemInfo)

            case let .signedIn(user):
                SignedInShellView(user: user)
                    // Switching profiles resets the whole shell (tabs, paths, caches) to Home.
                    .id(user.id)
            }
        }
    }
}

private struct LaunchView: View {
    var body: some View {
        ZStack {
            OnboardingBackground()
            VStack(spacing: 28) {
                LuneLockup(markSize: 56, showTagline: true, layout: .stacked)
                ProgressView()
                    .tint(LuneColor.inkSecondary)
            }
        }
    }
}

// MARK: - Signed-In Shell

enum AppTab: Hashable {
    case home
    case search
    case libraries
    case myList
    case collections
    case requests
    case library(String)
}

struct SignedInShellView: View {
    let user: UserDTO

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(NotificationsStore.self) private var notifications
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var selectedTab: AppTab = .home
    @State private var tabResetTokens: [AppTab: Int] = [:]
    @State private var homeDeepLinkDestination: AppDestination?
    @State private var librariesDeepLinkDestination: AppDestination?
    @State private var libraries: [LibraryDTO] = []
    @State private var initialHomeData: HomeInitialData?
    @State private var isReady = false
    @State private var showSettings = false
    @State private var showNotifications = false
    @State private var searchQuery = ""
    /// The screen-lit room behind every tab: screens publish their picture into it.
    @State private var ambient = LuneAmbientFocus()

    /// Coming back from the background refreshes after this long.
    private static let foregroundRefreshInterval: TimeInterval = 5
    /// Switching tabs refreshes at most this often, so flicking through tabs stays cheap.
    private static let tabSwitchRefreshInterval: TimeInterval = 30
    /// Live SSE events coalesce within this window and skip echoes of our own mutations.
    private static let liveEventRefreshInterval: TimeInterval = 2

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { newTab in
                // Re-selecting the active tab pops it to its root (the system convention); Home
                // always means "back to the start", even from a page pushed inside Home.
                if newTab == selectedTab {
                    tabResetTokens[newTab, default: 0] &+= 1
                }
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
                tabView
            } else {
                LaunchView()
            }
        }
        .environment(\.luneShowSettings, { showSettings = true })
        .environment(\.luneShowNotifications, { showNotifications = true })
        .appNotices(router, isActive: !showSettings)
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showNotifications) {
            NotificationsSheetView(
                libraries: libraries,
                onNavigate: handleNotificationRoute
            )
        }
        .sheet(isPresented: $bindableRouter.showProfileSwitcher) {
            ProfileSwitcherView()
        }
        .fullScreenCover(item: $bindableRouter.activePlayback) { request in
            // Playback is always cinema-dark, whatever the app appearance (like lune-web's TheaterPlayer).
            Group {
                if PlayerEnginePreference.current == .native {
                    NativePlayerView(request: request)
                } else {
                    LunePlayerView(request: request)
                }
            }
            .preferredColorScheme(.dark)
        }
        .onChange(of: session.collectionsEnabled) { _, enabled in
            if !enabled && selectedTab == .collections { selectedTab = .home }
        }
        .onChange(of: session.canAccessRequests) { _, canAccess in
            if !canAccess && selectedTab == .requests { selectedTab = .home }
        }
        .onChange(of: libraries.map(\.id)) { _, ids in
            if case let .library(id) = selectedTab, !ids.contains(id) { selectedTab = .home }
        }
        .task(id: router.libraryRefreshEpoch) {
            await loadLibraries()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // iOS keeps a suspended app alive for days: coming back must refetch libraries,
            // Continue Watching and Recently Added rather than show stale data.
            guard isReady, newPhase == .active, oldPhase != .active else { return }
            router.refreshIfStale(minimumInterval: Self.foregroundRefreshInterval)
            Task {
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
                if event.type == ServerEvent.userNotifications {
                    await notifications.refresh(enabled: session.notificationsEnabled)
                    continue
                }
                guard router.activePlayback == nil else { continue }
                router.refreshIfStale(minimumInterval: Self.liveEventRefreshInterval)
            }
        }
    }

    @ViewBuilder
    private var tabView: some View {
        let activeUser = session.currentUser ?? user
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                LuneTabNavigationStack(
                    resetToken: tabResetTokens[.home, default: 0],
                    deepLinkDestination: $homeDeepLinkDestination
                ) {
                    HomeView(libraries: libraries, initialData: initialHomeData)
                }
            }

            if isRegularWidth {
                // iPad: same hierarchy as tvOS (Home · My List, Libraries + Collections, Discover / Requests).
                Tab("My List", systemImage: "bookmark", value: AppTab.myList) {
                    LuneTabNavigationStack(resetToken: tabResetTokens[.myList, default: 0]) {
                        MyListView()
                    }
                }

                if !libraries.isEmpty || session.collectionsEnabled {
                    TabSection("Libraries") {
                        ForEach(libraries) { library in
                            let tab = AppTab.library(library.id)
                            Tab(
                                library.name,
                                systemImage: LuneShellFormat.libraryIcon(for: library.kind),
                                value: tab
                            ) {
                                LuneTabNavigationStack(resetToken: tabResetTokens[tab, default: 0]) {
                                    LibraryBrowseView(library: library)
                                }
                            }
                        }

                        if session.collectionsEnabled {
                            Tab("Collections", systemImage: LuneShellFormat.collectionsIcon, value: AppTab.collections) {
                                LuneTabNavigationStack(resetToken: tabResetTokens[.collections, default: 0]) {
                                    CollectionsView()
                                }
                            }
                        }
                    }
                }

                if session.canAccessRequests {
                    TabSection("Discover") {
                        requestsTab
                    }
                }
            } else {
                // iPhone: one Library tab mirrors the sidebar hierarchy (My List, then Libraries + Collections).
                Tab("Library", systemImage: "square.stack", value: AppTab.libraries) {
                    LuneTabNavigationStack(
                        resetToken: tabResetTokens[.libraries, default: 0],
                        deepLinkDestination: $librariesDeepLinkDestination
                    ) {
                        LibrariesHomeView(libraries: libraries)
                    }
                }

                if session.canAccessRequests {
                    requestsTab
                }
            }

            Tab(value: AppTab.search, role: .search) {
                LuneTabNavigationStack(resetToken: tabResetTokens[.search, default: 0]) {
                    SearchView(query: $searchQuery)
                }
                .searchable(text: $searchQuery, prompt: "Search")
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewSidebarFooter {
            SidebarFooterView(
                user: activeUser,
                showNotifications: session.notificationsEnabled && notifications.isSupported,
                unreadNotificationsCount: notifications.unreadCount,
                onNotifications: { showNotifications = true },
                onSettings: { showSettings = true },
                onProfile: { router.showProfileSwitcher = true }
            )
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // One wash behind the whole TabView, so the sidebar and tab-bar glass take its colour.
        // Sheets and the player sit outside it: playback is always cinema-dark.
        .background {
            LuneAmbientWash(focus: ambient)
        }
        .environment(ambient)
        // Choosing Search focuses its field straight away, like the Apple TV search screen.
        .tabViewSearchActivation(.searchTabSelection)
        .onChange(of: isRegularWidth) { _, regular in
            // The tab set differs per width; land on a tab that exists in the new layout.
            switch selectedTab {
            case .libraries where regular: selectedTab = .home
            case .myList, .collections, .library: if !regular { selectedTab = .libraries }
            default: break
            }
        }
    }

    /// Media Requests (TMDB Discover), when the server has requests on and this user may request.
    private var requestsTab: some TabContent<AppTab> {
        Tab("Requests", systemImage: "plus.rectangle.on.folder", value: AppTab.requests) {
            LuneTabNavigationStack(resetToken: tabResetTokens[.requests, default: 0]) {
                RequestsView()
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

    private func handleNotificationRoute(_ route: NotificationRoute) {
        switch route {
        case .requests:
            if session.canAccessRequests {
                selectedTab = .requests
            }
        case .myList:
            if isRegularWidth {
                selectedTab = .myList
            } else {
                selectedTab = .libraries
                librariesDeepLinkDestination = .myList
            }
        case .collections:
            guard session.collectionsEnabled else { return }
            if isRegularWidth {
                selectedTab = .collections
            } else {
                selectedTab = .libraries
                librariesDeepLinkDestination = .collections
            }
        case let .library(id):
            guard let library = libraries.first(where: { $0.id == id }) else { return }
            if isRegularWidth {
                selectedTab = .library(id)
            } else {
                selectedTab = .libraries
                librariesDeepLinkDestination = .library(library)
            }
        case .item, .series:
            selectedTab = .home
            homeDeepLinkDestination = route.homeDestination
        case .collection:
            guard session.collectionsEnabled else { return }
            selectedTab = .home
            homeDeepLinkDestination = route.homeDestination
        }
    }

    private func loadLibraries() async {
        if !isReady {
            let preloaded = await HomeFeed.preload(client: session.client)
            libraries = preloaded.libraries ?? []
            initialHomeData = preloaded
            isReady = true
            return
        }
        do {
            async let librariesTask = session.client.libraries()
            async let infoTask: Void = session.refreshSystemInfo()
            let (fetched, _) = try await (librariesTask, infoTask)
            libraries = fetched
        } catch {
            // Keep previously loaded libraries if a refresh fails transiently.
        }
    }
}

// MARK: - Settings Presentation Environment

private struct LuneShowSettingsKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

private struct LuneShowNotificationsKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    /// Opens the Settings sheet from any tab root's account button.
    var luneShowSettings: @MainActor () -> Void {
        get { self[LuneShowSettingsKey.self] }
        set { self[LuneShowSettingsKey.self] = newValue }
    }

    /// Opens the Notifications sheet from any tab root's toolbar bell button.
    var luneShowNotifications: @MainActor () -> Void {
        get { self[LuneShowNotificationsKey.self] }
        set { self[LuneShowNotificationsKey.self] = newValue }
    }
}

// MARK: - Per-Tab NavigationStack with Shared Destination Routing

/// One `NavigationStack` per tab with a typed `[AppDestination]` path, so `luneNavigate` can go
/// back to a destination already open instead of stacking another copy (series → episode →
/// series breadcrumb returns to the open series page). Same contract as the tvOS shell.
struct LuneTabNavigationStack<Content: View>: View {
    let resetToken: Int
    var deepLinkDestination: Binding<AppDestination?> = .constant(nil)
    @ViewBuilder let content: () -> Content

    @State private var path: [AppDestination] = []

    private func navigate(to destination: AppDestination) {
        if let index = path.lastIndex(of: destination) {
            path.removeSubrange((index + 1)...)
            return
        }
        path.append(destination)
    }

    var body: some View {
        NavigationStack(path: $path) {
            content()
                .environment(\.luneNavigate, navigate(to:))
                .navigationDestination(for: AppDestination.self) { destination in
                    destinationView(for: destination)
                        .environment(\.luneNavigate, navigate(to:))
                }
        }
        .onChange(of: resetToken) { _, _ in
            if !path.isEmpty { path = [] }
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

// MARK: - Sidebar Footer (iPad)

/// Pinned to the bottom of the iPad sidebar (ignored in the compact iPhone tab bar),
/// matching the tvOS 27+ sidebar footer: Settings above the active profile, with the
/// Notifications bell button beside the profile when enabled.
private struct SidebarFooterView: View {
    let user: UserDTO
    let showNotifications: Bool
    let unreadNotificationsCount: Int
    let onNotifications: () -> Void
    let onSettings: () -> Void
    let onProfile: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var badgeInk: Color {
        colorScheme == .dark ? LuneColor.onAccent : Color.white
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
                .padding(.bottom, 4)

            Button(action: onSettings) {
                HStack(spacing: 12) {
                    Image(systemName: "gearshape")
                        .font(.body)
                        .frame(width: 24)
                    Text("Settings")
                        .font(.body)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(LuneColor.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(minHeight: 44)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)

            HStack(spacing: 4) {
                Button(action: onProfile) {
                    HStack(spacing: 12) {
                        ProfileAvatarView(
                            avatarURL: user.avatarURL,
                            avatarIcon: user.avatarIcon,
                            size: 24
                        )
                        Text(user.displayName)
                            .font(.body)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(LuneColor.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(minHeight: 44)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("Switch profile, \(user.displayName)")

                if showNotifications {
                    Button(action: onNotifications) {
                        Image(systemName: "bell")
                            .font(.body)
                            .foregroundStyle(LuneColor.ink)
                            .overlay(alignment: .topTrailing) {
                                if unreadNotificationsCount > 0 {
                                    Text(NotificationsFormat.badgeLabel(for: unreadNotificationsCount))
                                        .font(.system(size: 10, weight: .bold))
                                        .luneTabular()
                                        .foregroundStyle(badgeInk)
                                        .padding(.horizontal, 4)
                                        .frame(minWidth: 16, minHeight: 16)
                                        .background(LuneColor.telemetry, in: Capsule())
                                        .offset(x: 5, y: -5)
                                        .allowsHitTesting(false)
                                }
                            }
                            .frame(width: 44, height: 44)
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .padding(.trailing, 8)
                    .accessibilityLabel(
                        unreadNotificationsCount > 0
                            ? "Notifications, \(unreadNotificationsCount) unread"
                            : "Notifications"
                    )
                }
            }
        }
        .padding(.bottom, 4)
    }
}

// MARK: - Account Toolbar Button

/// The notifications bell (when enabled) and active profile's avatar in the top-trailing toolbar
/// of every tab root.
struct AccountToolbarItem: ToolbarContent {
    @Environment(AuthSession.self) private var session
    @Environment(NotificationsStore.self) private var notifications
    @Environment(\.luneShowSettings) private var showSettings
    @Environment(\.luneShowNotifications) private var showNotifications
    @Environment(\.colorScheme) private var colorScheme

    private var badgeInk: Color {
        colorScheme == .dark ? LuneColor.onAccent : Color.white
    }

    var body: some ToolbarContent {
        if session.notificationsEnabled && notifications.isSupported {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showNotifications()
                } label: {
                    Image(systemName: "bell")
                        .overlay(alignment: .topTrailing) {
                            if notifications.unreadCount > 0 {
                                Text(NotificationsFormat.badgeLabel(for: notifications.unreadCount))
                                    .font(.system(size: 10, weight: .bold))
                                    .luneTabular()
                                    .foregroundStyle(badgeInk)
                                    .padding(.horizontal, 4)
                                    .frame(minWidth: 16, minHeight: 16)
                                    .background(LuneColor.telemetry, in: Capsule())
                                    .offset(x: 7, y: -6)
                                    .allowsHitTesting(false)
                            }
                        }
                }
                .accessibilityLabel(
                    notifications.unreadCount > 0
                        ? "Notifications, \(notifications.unreadCount) unread"
                        : "Notifications"
                )
            }
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showSettings()
            } label: {
                ProfileAvatarView(
                    avatarURL: session.currentUser?.avatarURL,
                    avatarIcon: session.currentUser?.avatarIcon,
                    size: 30
                )
            }
            .accessibilityLabel("Account and settings")
        }
    }
}
