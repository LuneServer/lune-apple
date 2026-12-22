import SwiftUI
import LuneKit
import LuneUI

/// Home screen: Full-bleed featured hero, Continue Watching / Next Up, My Watchlist,
/// and per-library Recently Added shelves loaded in parallel via `TaskGroup`. Nothing appears
/// twice: each row below the up-next rows leaves out what the hero and the rows above it show
/// (`HomeRows`), matching an episode to its series.
struct HomeView: View {
    let libraries: [LibraryDTO]
    let heroFocus: FocusState<Bool>.Binding

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together
    @Environment(\.luneNavigate) private var navigate
    @Environment(\.luneArtworkFetcher) private var artworkFetcher

    @State private var continueItems: [ContinueWatchingItemDTO]
    @State private var nextUpItems: [NextUpItemDTO]
    @State private var watchlistItems: [MediaItemSummaryDTO]
    @State private var libraryShelves: [HomeLibraryShelf]
    @State private var unwatchedPicks: [MediaItemSummaryDTO]
    @State private var isLoading: Bool
    @State private var errorMessage: String?
    @State private var didSkipInitialFetch = false
    /// Up-next card that currently holds focus (updates on every focus move).
    @State private var focusedUpNextKey: String?
    /// Up-next card the hero is featuring. Follows `focusedUpNextKey` after a short
    /// debounce and stays put when focus leaves the row, so Resume plays what was last hovered.
    @State private var featuredUpNextKey: String?
    /// The hero backdrop actually on screen (reported as it starts to fade in), which lights the
    /// room: following the hero's path instead lit the room before the picture had loaded.
    @State private var shownHeroBackdrop: String?
    /// Whether any button in the hero banner currently holds focus.
    @State private var isHeroFocused = false
    /// Key of the currently focused card in the pinned first Up Next shelf, if any.
    @State private var focusedPinnedUpNextKey: String?
    /// Whether the vertical scroll view is currently scrolled past offset 0.
    @State private var isScrolledPastTop = false

    private static let topAnchorID = "home-top-anchor"
    /// Pinned Hero + first Up Next shelf height (`1040pt` + `44pt` stack spacing = `1084pt`)
    /// so the next shelf starts cleanly below the `1080pt` tvOS viewport at scroll offset 0.
    private static let pinnedTopSectionMinHeight: CGFloat = 1040
    private static let shelfStackSpacing: CGFloat = 44
    private static let heroToUpNextSpacing: CGFloat = 24
    private static let upNextCardWidth: CGFloat = 420
    private static let upNextCardHeight: CGFloat = 236

    private struct TopScrollPinKey: Equatable {
        let isTopSectionFocused: Bool
        let isScrolledPastTop: Bool
    }

    private struct UpNextRow: Identifiable {
        let title: String
        let entries: [HomeUpNextItem]
        var id: String { title }
    }

    init(
        libraries: [LibraryDTO],
        initialData: HomeInitialData? = nil,
        heroFocus: FocusState<Bool>.Binding
    ) {
        self.libraries = libraries
        self.heroFocus = heroFocus
        _continueItems = State(initialValue: initialData?.continueItems ?? [])
        _nextUpItems = State(initialValue: initialData?.nextUpItems ?? [])
        _watchlistItems = State(initialValue: initialData?.watchlistItems ?? [])
        _libraryShelves = State(initialValue: initialData?.libraryShelves ?? [])
        _unwatchedPicks = State(initialValue: initialData?.unwatchedPicks ?? [])
        _isLoading = State(initialValue: initialData == nil)
        _didSkipInitialFetch = State(initialValue: initialData != nil)
    }

    private var combineNextUp: Bool {
        session.currentUser?.preferences.combineNextUp ?? true
    }

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    private var combinedContinueWatching: [HomeUpNextItem] {
        LuneClient.combineContinueWatching(continueItems, nextUp: nextUpItems)
    }

    private var continueWatchingEntries: [HomeUpNextItem] {
        continueItems.map { entry in
            HomeUpNextItem(
                item: entry.item,
                progress: entry.progress,
                lastPlayedAt: entry.progress.lastPlayedAt ?? entry.item.createdAt,
                isNextUp: false
            )
        }
    }

    private var nextUpEntries: [HomeUpNextItem] {
        nextUpItems.map { entry in
            HomeUpNextItem(item: entry.item, progress: nil, lastPlayedAt: entry.lastPlayedAt, isNextUp: true)
        }
    }

    /// Up-next entries in on-screen order; the hero features the focused one (or the first).
    private var heroUpNextCandidates: [HomeUpNextItem] {
        combineNextUp ? combinedContinueWatching : continueWatchingEntries + nextUpEntries
    }

    /// Up-next shelves in display order.
    private var upNextRows: [UpNextRow] {
        if combineNextUp {
            let combined = combinedContinueWatching
            return combined.isEmpty ? [] : [UpNextRow(title: "Continue watching", entries: combined)]
        }
        var rows: [UpNextRow] = []
        let resume = continueWatchingEntries
        if !resume.isEmpty { rows.append(UpNextRow(title: "Continue watching", entries: resume)) }
        let upNext = nextUpEntries
        if !upNext.isEmpty { rows.append(UpNextRow(title: "Next up", entries: upNext)) }
        return rows
    }

    private static func upNextKey(_ entry: HomeUpNextItem) -> String {
        "\(entry.isNextUp ? "next" : "resume"):\(entry.item.id)"
    }

    private var showWatchTogetherInvites: Bool {
        session.systemInfo?.watchTogetherEnabled == true && !together.invites.isEmpty
    }

    /// Whether the first Up Next shelf sits directly below the hero (no Watch Together invites
    /// pushing it down) and should keep the hero pinned at scroll offset 0 while focused.
    private var canPinFirstUpNextShelf: Bool {
        heroContent != nil && !showWatchTogetherInvites && !upNextRows.isEmpty
    }

    /// Up-next shelves below the pinned top section (empty when only one shelf exists and it's
    /// pinned, or all rows when Watch Together invites push Continue Watching down).
    private var remainingUpNextRows: [UpNextRow] {
        canPinFirstUpNextShelf ? Array(upNextRows.dropFirst()) : upNextRows
    }

    /// True while focus sits in either the hero banner or the pinned first Up Next shelf.
    private var isTopSectionFocused: Bool {
        isHeroFocused || (canPinFirstUpNextShelf && focusedPinnedUpNextKey != nil)
    }

    /// The hero's title when nothing is in progress: an unwatched pick, else the newest arrival.
    private var fallbackFeature: HomeFallbackFeature? {
        HomeFallbackFeature.choose(picks: unwatchedPicks, shelves: libraryShelves)
    }

    private var heroContent: HeroBannerContent? {
        let candidates = heroUpNextCandidates
        if let featuredUpNextKey,
           let featured = candidates.first(where: { Self.upNextKey($0) == featuredUpNextKey }) {
            return makeHero(from: featured)
        }
        if let first = candidates.first {
            return makeHero(from: first)
        }
        switch fallbackFeature {
        case let .pick(item):
            return makeHero(
                from: HomeUpNextItem(item: item, progress: nil, lastPlayedAt: item.createdAt, isNextUp: false),
                reason: HomeFallbackFeature.pickReason
            )
        case let .recent(entry, libraryName):
            return makeHero(from: entry, libraryName: libraryName)
        case nil:
            return nil
        }
    }

    /// Watchlist and Recently Added with whatever the hero and up-next rows show left out.
    private var dedupedRows: HomeRows {
        HomeRows(
            upNext: heroUpNextCandidates,
            fallback: fallbackFeature,
            watchlist: watchlistItems,
            shelves: libraryShelves
        )
    }

    var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if isLoading && heroContent == nil && libraryShelves.isEmpty {
                VStack(spacing: 24) {
                    ProgressView()
                        .tint(LuneColor.inkSecondary)
                    Text("Loading your universe…")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else if let errorMessage, heroContent == nil && libraryShelves.isEmpty {
                emptyState(
                    title: "Couldn't load Home",
                    message: errorMessage,
                    showRetry: true
                )
            } else if heroContent == nil && libraryShelves.isEmpty && watchlistItems.isEmpty {
                emptyState(
                    title: "Your library is ready",
                    message: "Add movies, shows, or anime to your Lune server to start watching.",
                    showRetry: true
                )
            } else {
                let rows = dedupedRows
                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        // Not lazy: a LazyVStack estimates the height of shelves it hasn't built yet, and a
                        // quick run of Down presses scrolled to that estimate, past the real end, leaving the
                        // last shelf stranded mid-screen until focus moved sideways.
                        VStack(alignment: .leading, spacing: Self.shelfStackSpacing) {
                            if let hero = heroContent {
                                if canPinFirstUpNextShelf, let firstRow = upNextRows.first {
                                    VStack(alignment: .leading, spacing: Self.heroToUpNextSpacing) {
                                        heroBanner(hero)
                                        upNextShelf(firstRow, isPinnedToHero: true)
                                    }
                                    .frame(minHeight: Self.pinnedTopSectionMinHeight, alignment: .top)
                                    .id(Self.topAnchorID)
                                } else {
                                    heroBanner(hero)
                                        .id(Self.topAnchorID)
                                }
                            }

                            if showWatchTogetherInvites {
                                watchTogetherInvitesShelf
                            }

                            ForEach(remainingUpNextRows) { row in
                                upNextShelf(row, isPinnedToHero: false)
                            }

                            if !rows.watchlist.isEmpty {
                                MediaShelfView(title: "My Watchlist", itemSpacing: 36) {
                                    ForEach(rows.watchlist) { item in
                                        LunePosterCard(
                                            title: item.kind == "episode" ? (item.seriesTitle ?? item.title) : item.title,
                                            subtitle: LuneShellFormat.cardSubtitle(for: item),
                                            artworkPath: item.posterURL,
                                            badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources)
                                        ) {
                                            navigate(.item(id: item.id))
                                        }
                                        .contextMenu {
                                            Button(role: .destructive) {
                                                Task { await removeFromWatchlist(itemID: item.id) }
                                            } label: {
                                                Label("Remove from Watchlist", systemImage: "bookmark.slash")
                                            }
                                        }
                                    }
                                }
                            }

                            ForEach(rows.shelves) { shelf in
                                if !shelf.entries.isEmpty {
                                    MediaShelfView(
                                        title: "Recently added in \(shelf.library.name)",
                                        itemSpacing: 36,
                                        seeAllAction: {
                                            navigate(.recent(libraryID: shelf.library.id, name: shelf.library.name))
                                        }
                                    ) {
                                        ForEach(shelf.entries) { entry in
                                            switch entry {
                                            case let .series(series, newEpisodeCount, _, _, watched):
                                                LunePosterCard(
                                                    title: series.title,
                                                    subtitle: LuneShellFormat.newEpisodesSubtitle(count: newEpisodeCount),
                                                    artworkPath: series.posterURL,
                                                    badges: LuneShellFormat.posterBadges(for: series, enabled: enabledBadges, sources: session.activeRatingSources),
                                                    isWatched: watched
                                                ) {
                                                    navigate(.series(libraryID: series.libraryID, title: series.title))
                                                }
                                            case let .item(item, _, watched):
                                                LunePosterCard(
                                                    title: LuneShellFormat.cardTitle(for: item),
                                                    subtitle: LuneShellFormat.recentCardSubtitle(for: item),
                                                    artworkPath: item.posterURL,
                                                    badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources),
                                                    isWatched: watched
                                                ) {
                                                    navigate(.item(id: item.id))
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        // No padding past the last shelf: the scroll view already keeps the standard 60pt
                        // bottom safe area, and the shelf's own 18pt row padding leaves the focused card's
                        // lift and shadow room. An extra 80pt here stranded the last shelf about 160pt
                        // above the screen's edge, however focus got there.
                    }
                    .scrollEdgeEffectStyle(.soft, for: .top)
                    .contentMargins(.all, 0, for: .scrollContent)
                    .ignoresSafeArea(edges: [.top, .horizontal])
                    .onScrollGeometryChange(for: Bool.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top > 1
                    } action: { _, scrolled in
                        isScrolledPastTop = scrolled
                    }
                    .onChange(of: canPinFirstUpNextShelf) { _, canPin in
                        if !canPin {
                            focusedPinnedUpNextKey = nil
                        }
                    }
                    .task(id: TopScrollPinKey(
                        isTopSectionFocused: isTopSectionFocused,
                        isScrolledPastTop: isScrolledPastTop
                    )) {
                        guard isTopSectionFocused, isScrolledPastTop else { return }
                        // Brief settle window so focus moving downward off Continue Watching
                        // cancels this task before firing, while returning upward from lower
                        // shelves (or any focus-engine nudge) glides cleanly back to offset 0.
                        try? await Task.sleep(for: .milliseconds(50))
                        guard !Task.isCancelled, isTopSectionFocused, isScrolledPastTop else { return }
                        withAnimation(.easeOut(duration: 0.32)) {
                            scrollProxy.scrollTo(Self.topAnchorID, anchor: .top)
                        }
                    }
                    .task(id: focusedUpNextKey) {
                        // Debounce so sweeping across the row doesn't thrash the hero backdrop.
                        guard let key = focusedUpNextKey, key != featuredUpNextKey else { return }
                        try? await Task.sleep(for: .milliseconds(220))
                        guard !Task.isCancelled else { return }
                        // No withAnimation: the hero text switches instantly, and only the
                        // backdrop cross-fades (LuneArtworkImage animates its own swap). Animating
                        // the whole hero double-exposed both titles, and if focus moved up mid-fade
                        // the user landed on a ghosted, still-changing hero.
                        featuredUpNextKey = key
                    }
                }
            }
        }
        // The hero's picture as it appears (so the room changes with it), or a focused card in the
        // shelves below; the up-next rows change the hero, so their cards don't light it directly.
        // The hero's next picture is rendered ahead, from the moment focus lands on its card.
        .luneAmbientSource(
            heroRoomPath,
            upcoming: upcomingHeroBackdrop,
            followsFocus: true,
            immediate: true
        )
        .task(id: "\(libraries.map(\.id).joined(separator: ","))|\(router.libraryRefreshEpoch)") {
            if didSkipInitialFetch {
                didSkipInitialFetch = false
                return
            }
            await loadHome()
        }
        .onChange(of: combineNextUp) { _, _ in
            prunePinnedFocusIfNeeded()
            syncTopShelf()
        }
    }

    // MARK: - Hero, Shelves, Cards & Empty State

    private func heroBanner(_ hero: HeroBannerContent) -> some View {
        HeroBannerView(
            content: hero,
            primaryFocus: heroFocus,
            onFocusChange: { isHeroFocused = $0 },
            onBackdropShown: { shownHeroBackdrop = $0 },
            onPrimaryAction: { playOrOpen(hero) },
            onDetailsAction: { navigate(hero.detailDestination) }
        )
    }

    private func playOrOpen(_ hero: HeroBannerContent) {
        if let request = hero.playbackRequest {
            router.activePlayback = request
        } else {
            navigate(hero.detailDestination)
        }
    }

    private func upNextShelf(_ row: UpNextRow, isPinnedToHero: Bool) -> some View {
        MediaShelfView(
            title: row.title,
            itemSpacing: 34,
            headerSpacing: 12,
            rowVerticalPadding: 16
        ) {
            ForEach(row.entries) { entry in
                upNextCard(entry, isPinnedToHero: isPinnedToHero)
            }
        }
        .luneAmbientFocusSourcesIgnored()
    }

    /// What lights the room from the hero: the backdrop on screen once it has appeared (so the
    /// room never runs ahead of the picture), nothing when the hero has no backdrop.
    private var heroRoomPath: String? {
        guard let path = heroContent?.backdropPath, !path.isEmpty else { return nil }
        return shownHeroBackdrop ?? path
    }

    /// The picture the hero is about to show: the focused up-next card's as soon as focus lands,
    /// before the hero's debounce, so the room has it rendered by the time the hero swaps.
    private var upcomingHeroBackdrop: String? {
        if let focusedUpNextKey,
           let focused = heroUpNextCandidates.first(where: { Self.upNextKey($0) == focusedUpNextKey }) {
            return makeHero(from: focused).backdropPath
        }
        return heroContent?.backdropPath
    }

    @ViewBuilder
    private func upNextCard(_ entry: HomeUpNextItem, isPinnedToHero: Bool) -> some View {
        let item = entry.item
        let key = Self.upNextKey(entry)
        let cardTitle = item.kind == "episode" ? (item.seriesTitle ?? item.title) : item.title
        let epCode = LuneShellFormat.episodeCode(
            season: item.seasonNumber,
            episode: item.episodeNumber,
            absolute: item.absoluteEpisodeNumber
        )
        // Continue Watching shows the time left rather than the full runtime.
        let timeLabel = LuneShellFormat.formatRemaining(progress: entry.progress, itemDurationMS: item.durationMS)
            ?? LuneShellFormat.formatDuration(ms: item.durationMS)
        // A title that only repeats the code (no metadata yet) is left off.
        let repeatsCode = epCode.map { EpisodeCode.isRepeated(by: item.title, code: $0) } ?? false
        let cardSub: String? = item.kind == "episode" ? (repeatsCode ? nil : item.title) : timeLabel

        LuneBackdropCard(
            title: cardTitle,
            subtitle: cardSub,
            episodeCode: epCode,
            artworkPath: item.backdropURL ?? item.posterURL,
            progress: entry.progress?.fractionCompleted,
            trailingBadge: entry.isNextUp ? "Up next" : timeLabel,
            width: Self.upNextCardWidth,
            height: Self.upNextCardHeight,
            onFocusChange: { focused in
                if focused {
                    focusedUpNextKey = key
                } else if focusedUpNextKey == key {
                    // Focus left the row (e.g. up to the hero) before the debounce fired:
                    // clearing the key cancels the pending swap, so the hero never
                    // cross-fades under the user as focus lands on its buttons.
                    focusedUpNextKey = nil
                }
                if isPinnedToHero {
                    if focused {
                        focusedPinnedUpNextKey = key
                    } else if focusedPinnedUpNextKey == key {
                        focusedPinnedUpNextKey = nil
                    }
                }
            }
        ) {
            navigate(.item(id: item.id))
        }
        .contextMenu {
            Button {
                router.play(
                    itemID: item.id,
                    title: LuneShellFormat.cardTitle(for: item),
                    startPositionMs: entry.progress?.positionMS
                )
            } label: {
                Label(
                    entry.progress != nil ? "Resume playback" : "Play",
                    systemImage: "play.fill"
                )
            }

            if let seriesTitle = item.seriesTitle, !seriesTitle.isEmpty {
                Button {
                    navigate(.series(libraryID: item.libraryID, title: seriesTitle))
                } label: {
                    Label("Go to series", systemImage: "tv")
                }
            }

            Button(role: .destructive) {
                Task { await removeFromUpNext(entry) }
            } label: {
                Label(
                    entry.isNextUp ? "Remove from Next up" : "Remove from Continue watching",
                    systemImage: "xmark.circle"
                )
            }
        }
    }

    private func emptyState(title: String, message: String, showRetry: Bool) -> some View {
        VStack(spacing: 24) {
            LuneHorizonMark(size: 64)
            Text(title)
                .font(LuneFont.sectionTitle)
                .foregroundStyle(LuneColor.ink)
            Text(message)
                .font(LuneFont.body)
                .foregroundStyle(LuneColor.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 720)
            if showRetry {
                LuneSecondaryGlassButton("Try again", systemImage: "arrow.clockwise") {
                    Task { await loadHome() }
                }
                .padding(.top, 8)
            }
        }
        .padding(60)
    }

    // MARK: - Hero Builders

    /// `reason` overrides the up-next reason, for an unwatched pick featured in an empty queue.
    private func makeHero(from entry: HomeUpNextItem, reason: String? = nil) -> HeroBannerContent {
        let item = entry.item
        let isEpisode = item.kind == "episode"
        let displayTitle = isEpisode ? (item.seriesTitle ?? item.title) : item.title

        var subtitleParts: [String] = []
        if isEpisode {
            let code = LuneShellFormat.episodeCode(
                season: item.seasonNumber,
                episode: item.episodeNumber,
                absolute: item.absoluteEpisodeNumber
            )
            if let code {
                subtitleParts.append(code)
            }
            if !item.title.isEmpty && item.title != displayTitle
                && !(code.map { EpisodeCode.isRepeated(by: item.title, code: $0) } ?? false) {
                subtitleParts.append(item.title)
            }
        } else if let year = item.year, year > 0 {
            subtitleParts.append(String(year))
        }
        if let duration = LuneShellFormat.formatRemaining(progress: entry.progress, itemDurationMS: item.durationMS)
            ?? LuneShellFormat.formatDuration(ms: item.durationMS) {
            subtitleParts.append(duration)
        }

        var pills: [String] = []
        if let res = LuneShellFormat.formatResolution(width: item.videoWidth, height: item.videoHeight) {
            pills.append(res)
        }
        if let hdr = LuneShellFormat.formatHDR(item.videoHDR) {
            pills.append(hdr)
        }

        let isResuming = (entry.progress?.positionMS ?? 0) > 0
        return HeroBannerContent(
            reason: reason ?? (entry.isNextUp ? "Next up" : "Continue watching"),
            title: displayTitle,
            subtitleParts: subtitleParts,
            ratingBadges: LuneShellFormat.ratingBadges(
                rating: item.rating,
                ratingVotes: item.ratingVotes,
                externalRatings: item.externalRatings,
                activeSources: session.activeRatingSources,
                isEpisode: item.kind == "episode"
            ),
            contentRating: item.contentRating,
            technicalPills: pills,
            isDualAudio: item.dualAudio ?? false,
            overview: item.overview,
            backdropPath: item.backdropURL ?? item.posterURL,
            primaryLabel: isResuming ? "Resume" : "Play",
            primarySystemImage: "play.fill",
            playbackRequest: PlaybackLaunchRequest(
                itemID: item.id,
                title: item.title,
                startPositionMs: entry.progress?.positionMS
            ),
            detailDestination: .item(id: item.id),
            resumeProgress: DetailFacts.resumeFraction(entry.progress, fallbackDurationMS: item.durationMS)
        )
    }

    private func makeHero(from entry: RecentlyAddedEntryDTO, libraryName: String) -> HeroBannerContent {
        switch entry {
        case let .series(series, _, _, _, _):
            var subtitleParts: [String] = []
            if let year = series.year, year > 0 { subtitleParts.append(String(year)) }
            if series.seasonCount > 0 {
                subtitleParts.append(series.seasonCount == 1 ? "1 season" : "\(series.seasonCount) seasons")
            }

            var pills: [String] = []
            if let res = LuneShellFormat.formatResolution(width: series.videoWidth, height: series.videoHeight) {
                pills.append(res)
            }
            if let hdr = LuneShellFormat.formatHDR(series.videoHDR) {
                pills.append(hdr)
            }

            return HeroBannerContent(
                reason: "New in \(libraryName)",
                title: series.title,
                subtitleParts: subtitleParts,
                ratingBadges: LuneShellFormat.ratingBadges(
                    rating: series.rating,
                    ratingVotes: series.ratingVotes,
                    externalRatings: series.externalRatings,
                    activeSources: session.activeRatingSources,
                    isEpisode: false
                ),
                contentRating: series.contentRating,
                technicalPills: pills,
                isDualAudio: series.dualAudio ?? false,
                overview: series.overview,
                backdropPath: series.backdropURL ?? series.posterURL,
                primaryLabel: "Open series",
                primarySystemImage: "play.tv",
                playbackRequest: nil,
                detailDestination: .series(libraryID: series.libraryID, title: series.title)
            )

        case let .item(item, _, _):
            var subtitleParts: [String] = []
            if item.kind == "episode", let episodeLine = LuneShellFormat.recentCardSubtitle(for: item) {
                subtitleParts.append(episodeLine)
            } else if let year = item.year, year > 0 {
                subtitleParts.append(String(year))
            }
            if let duration = LuneShellFormat.formatDuration(ms: item.durationMS) { subtitleParts.append(duration) }

            var pills: [String] = []
            if let res = LuneShellFormat.formatResolution(width: item.videoWidth, height: item.videoHeight) {
                pills.append(res)
            }
            if let hdr = LuneShellFormat.formatHDR(item.videoHDR) {
                pills.append(hdr)
            }

            return HeroBannerContent(
                reason: "New in \(libraryName)",
                title: item.title,
                subtitleParts: subtitleParts,
                ratingBadges: LuneShellFormat.ratingBadges(
                    rating: item.rating,
                    ratingVotes: item.ratingVotes,
                    externalRatings: item.externalRatings,
                    activeSources: session.activeRatingSources,
                    isEpisode: item.kind == "episode"
                ),
                contentRating: item.contentRating,
                technicalPills: pills,
                isDualAudio: item.dualAudio ?? false,
                overview: item.overview,
                backdropPath: item.backdropURL ?? item.posterURL,
                primaryLabel: "Play",
                primarySystemImage: "play.fill",
                playbackRequest: PlaybackLaunchRequest(itemID: item.id, title: item.title),
                detailDestination: .item(id: item.id)
            )
        }
    }

    // MARK: - Parallel Data Loading

    static func preload(client: LuneClient) async -> HomeInitialData {
        let targetLibraries = (try? await client.libraries()) ?? []
        async let fetchedContinue = (try? await client.continueWatching(limit: 20)) ?? []
        async let fetchedNextUp = (try? await client.nextUp(limit: 20)) ?? []
        async let fetchedWatchlist = (try? await client.watchlist(limit: 20))?.items ?? []
        async let fetchedPicks = HomeUnwatchedPicks.fetch(client: client)

        let shelves = await withTaskGroup(of: (Int, HomeLibraryShelf)?.self) { group in
            for (index, library) in targetLibraries.enumerated() {
                group.addTask {
                    let entries = await Self.fetchRecentEntries(for: library, client: client, limit: 15) ?? []
                    return (index, HomeLibraryShelf(library: library, entries: entries))
                }
            }
            var indexed: [(Int, HomeLibraryShelf)] = []
            for await result in group {
                if let result {
                    indexed.append(result)
                }
            }
            return indexed.sorted { $0.0 < $1.0 }.map(\.1)
        }

        return HomeInitialData(
            libraries: targetLibraries,
            continueItems: await fetchedContinue,
            nextUpItems: await fetchedNextUp,
            watchlistItems: await fetchedWatchlist,
            libraryShelves: shelves,
            unwatchedPicks: await fetchedPicks ?? []
        )
    }

    private func loadHome() async {
        isLoading = true
        errorMessage = nil

        let client = session.client
        let previousShelves = Dictionary(uniqueKeysWithValues: libraryShelves.map { ($0.library.id, $0.entries) })
        let targetLibraries: [LibraryDTO]
        if libraries.isEmpty {
            targetLibraries = (try? await client.libraries()) ?? []
        } else {
            targetLibraries = libraries
        }

        async let fetchedContinue = (try? await client.continueWatching(limit: 20)) ?? []
        async let fetchedNextUp = (try? await client.nextUp(limit: 20)) ?? []
        async let fetchedWatchlist = (try? await client.watchlist(limit: 20))?.items ?? []
        async let fetchedPicks = HomeUnwatchedPicks.fetch(client: client)

        let shelves = await withTaskGroup(of: (Int, HomeLibraryShelf)?.self) { group in
            for (index, library) in targetLibraries.enumerated() {
                let fallback = previousShelves[library.id] ?? []
                group.addTask {
                    let entries = await Self.fetchRecentEntries(for: library, client: client, limit: 15) ?? fallback
                    return (index, HomeLibraryShelf(library: library, entries: entries))
                }
            }
            var indexed: [(Int, HomeLibraryShelf)] = []
            for await result in group {
                if let result {
                    indexed.append(result)
                }
            }
            return indexed.sorted { $0.0 < $1.0 }.map(\.1)
        }

        guard !Task.isCancelled else { return }
        continueItems = await fetchedContinue
        nextUpItems = await fetchedNextUp
        watchlistItems = await fetchedWatchlist
        // A failed picks request keeps the last picks rather than swapping the hero.
        if let picks = await fetchedPicks { unwatchedPicks = picks }
        libraryShelves = shelves
        prunePinnedFocusIfNeeded()
        isLoading = false
        syncTopShelf()
    }

    private func prunePinnedFocusIfNeeded() {
        guard let focusedKey = focusedPinnedUpNextKey else { return }
        let stillInFirstRow = canPinFirstUpNextShelf
            && (upNextRows.first?.entries.contains { Self.upNextKey($0) == focusedKey } ?? false)
        if !stillInFirstRow {
            focusedPinnedUpNextKey = nil
        }
    }

    private func syncTopShelf() {
        let continueSnapshot = continueItems
        let nextUpSnapshot = nextUpItems
        let combine = combineNextUp
        let fetcher = artworkFetcher
        Task {
            await TopShelfSync.shared.sync(
                continueItems: continueSnapshot,
                nextUpItems: nextUpSnapshot,
                combineNextUp: combine,
                fetchArtwork: fetcher
            )
        }
    }

    private nonisolated static func fetchRecentEntries(
        for library: LibraryDTO,
        client: LuneClient,
        limit: Int
    ) async -> [RecentlyAddedEntryDTO]? {
        try? await client.recentlyAdded(libraryID: library.id, limit: limit)
    }

    // MARK: - Context Menu Mutations

    /// Removes a Continue Watching / Next Up card. Clearing an episode's progress alone would
    /// bring its series straight back as Next Up, so episodes also hide the series from Next Up
    /// until the user plays one of its episodes again (matches lune-web).
    private func removeFromUpNext(_ entry: HomeUpNextItem) async {
        let item = entry.item
        let seriesKey = item.kind == "episode" ? item.seriesTitle?.lowercased() : nil
        let hasSeries = !(seriesKey ?? "").isEmpty
        let hadProgress = continueItems.contains { $0.item.id == item.id }
        do {
            if hadProgress {
                try await session.client.clearProgress(itemID: item.id)
            }
            if hasSeries {
                try await session.client.hideNextUp(itemID: item.id)
            }
            continueItems.removeAll { $0.item.id == item.id }
            nextUpItems.removeAll { other in
                other.item.id == item.id
                    || (hasSeries
                        && other.item.kind == "episode"
                        && other.item.libraryID == item.libraryID
                        && other.item.seriesTitle?.lowercased() == seriesKey)
            }
            prunePinnedFocusIfNeeded()
            syncTopShelf()
            router.notifyLibraryMutation()
        } catch {
            // Keep UI consistent on transient failure
        }
    }

    private func removeFromWatchlist(itemID: String) async {
        do {
            try await session.client.removeFromWatchlist(itemID: itemID)
            watchlistItems.removeAll { $0.id == itemID }
            router.notifyLibraryMutation()
        } catch {
            // Keep UI consistent on transient failure
        }
    }

    // MARK: - Watch Together Invites Shelf

    private var watchTogetherInvitesShelf: some View {
        MediaShelfView(title: "Watch Together invites", itemSpacing: 28) {
            ForEach(together.invites) { invite in
                HStack(spacing: 22) {
                    ProfileAvatarCircle(
                        avatarURL: invite.fromAvatarURL,
                        avatarIcon: invite.fromAvatarIcon,
                        size: 64
                    )
                    .overlay(Circle().strokeBorder(LuneColor.tone.opacity(0.22), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(invite.fromDisplayName) invited you")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(LuneColor.telemetry)
                            .lineLimit(1)
                        Text(together.itemTitle(for: invite))
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(LuneColor.ink)
                            .lineLimit(1)
                        Text("\(invite.state == .lobby ? "Waiting to start" : "Already watching") · \(invite.memberCount) in the room")
                            .font(.system(size: 19, weight: .regular))
                            .foregroundStyle(LuneColor.inkSecondary)
                            .lineLimit(1)
                    }
                    .frame(minWidth: 260, maxWidth: 380, alignment: .leading)

                    HStack(spacing: 14) {
                        LunePrimaryButton("Join", systemImage: "person.2.fill") {
                            Task {
                                if let membership = try? await together.acceptInvite(invite) {
                                    router.play(
                                        itemID: membership.room.itemID,
                                        startPositionMs: Int64(membership.expectedPositionMS())
                                    )
                                }
                            }
                        }

                        LuneSecondaryGlassButton("Decline", minHeight: 56) {
                            Task { try? await together.declineInvite(invite) }
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous))
            }
        }
    }
}
