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
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.luneArtworkFetcher) private var artworkFetcher

    @State private var feed: HomeFeed
    /// Where focus is, and what the hero shows because of it. This view never reads it in `body`:
    /// it changes on every press of the remote, and only the hero, the room and the scroll pin
    /// follow it (`HomeHero`, `HomeRoomSource`, `HomeFocusFollower`).
    @State private var focus = HomeFocus()

    private static let topAnchorID = "home-top-anchor"
    /// Pinned Hero + first Up Next shelf height (`1040pt` + `44pt` stack spacing = `1084pt`)
    /// so the next shelf starts cleanly below the `1080pt` tvOS viewport at scroll offset 0.
    private static let pinnedTopSectionMinHeight: CGFloat = 1040
    private static let shelfStackSpacing: CGFloat = 44
    private static let heroToUpNextSpacing: CGFloat = 24
    private static let upNextCardWidth: CGFloat = 420
    private static let upNextCardHeight: CGFloat = 236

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
        _feed = State(initialValue: HomeFeed(initial: initialData))
    }

    private var combineNextUp: Bool {
        session.currentUser?.preferences.combineNextUp ?? true
    }

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    private var combinedContinueWatching: [HomeUpNextItem] {
        LuneClient.combineContinueWatching(feed.continueItems, nextUp: feed.nextUpItems)
    }

    private var continueWatchingEntries: [HomeUpNextItem] {
        feed.continueItems.map { entry in
            HomeUpNextItem(
                item: entry.item,
                progress: entry.progress,
                lastPlayedAt: entry.progress.lastPlayedAt ?? entry.item.createdAt,
                isNextUp: false
            )
        }
    }

    private var nextUpEntries: [HomeUpNextItem] {
        feed.nextUpItems.map { entry in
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


    private var showWatchTogetherInvites: Bool {
        session.systemInfo?.watchTogetherEnabled == true && !together.invites.isEmpty
    }

    /// What Home shows, worked out once each time it is drawn.
    private struct Layout {
        let candidates: [HomeUpNextItem]
        let upNextRows: [UpNextRow]
        /// The hero's title when nothing is in progress: an unwatched pick, else the newest arrival.
        let fallback: HomeFallbackFeature?
        /// Watchlist and Recently Added with whatever the hero and up-next rows show left out.
        let rows: HomeRows
        /// Whether the first Up Next shelf sits directly below the hero (no Watch Together invites
        /// pushing it down) and should keep the hero pinned at scroll offset 0 while focused.
        let pinsFirstShelf: Bool

        var hasHero: Bool { !candidates.isEmpty || fallback != nil }

        /// Up-next shelves below the pinned top section (empty when only one shelf exists and it's
        /// pinned, or all rows when Watch Together invites push Continue Watching down).
        var remainingUpNextRows: [UpNextRow] {
            pinsFirstShelf ? Array(upNextRows.dropFirst()) : upNextRows
        }
    }

    private var layout: Layout {
        let candidates = heroUpNextCandidates
        let rows = upNextRows
        let fallback = HomeFallbackFeature.choose(picks: feed.unwatchedPicks, shelves: feed.libraryShelves)
        return Layout(
            candidates: candidates,
            upNextRows: rows,
            fallback: fallback,
            rows: HomeRows(
                upNext: candidates,
                fallback: fallback,
                watchlist: feed.watchlistItems,
                shelves: feed.libraryShelves
            ),
            pinsFirstShelf: !showWatchTogetherInvites && !rows.isEmpty
        )
    }

    var body: some View {
        let layout = layout
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if feed.isLoading && !layout.hasHero {
                VStack(spacing: 24) {
                    ProgressView()
                        .tint(LuneColor.inkSecondary)
                    Text("Loading your universe…")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else if let errorMessage = feed.errorMessage, !layout.hasHero {
                emptyState(
                    title: "Couldn't load Home",
                    message: errorMessage,
                    showRetry: true
                )
            } else if !layout.hasHero && feed.libraryShelves.allSatisfy(\.entries.isEmpty) && feed.watchlistItems.isEmpty {
                emptyState(
                    title: "Your library is ready",
                    message: "Add movies, shows, or anime to your Lune server to start watching.",
                    showRetry: true
                )
            } else {
                let rows = layout.rows
                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        // Not lazy: a LazyVStack estimates the height of shelves it hasn't built yet, and a
                        // quick run of Down presses scrolled to that estimate, past the real end, leaving the
                        // last shelf stranded mid-screen until focus moved sideways.
                        VStack(alignment: .leading, spacing: Self.shelfStackSpacing) {
                            if layout.hasHero {
                                if layout.pinsFirstShelf, let firstRow = layout.upNextRows.first {
                                    VStack(alignment: .leading, spacing: Self.heroToUpNextSpacing) {
                                        hero(layout)
                                        upNextShelf(firstRow, isPinnedToHero: true)
                                    }
                                    .frame(minHeight: Self.pinnedTopSectionMinHeight, alignment: .top)
                                    .id(Self.topAnchorID)
                                } else {
                                    hero(layout)
                                        .id(Self.topAnchorID)
                                }
                            }

                            if showWatchTogetherInvites {
                                watchTogetherInvitesShelf
                            }

                            ForEach(layout.remainingUpNextRows) { row in
                                upNextShelf(row, isPinnedToHero: false)
                            }

                            if !rows.watchlist.isEmpty {
                                MediaShelfView(title: "My watchlist", itemSpacing: 36) {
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
                                                Task { await removeFromWatchlist(item) }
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
                        focus.isScrolledPastTop = scrolled
                    }
                    .onChange(of: layout.pinsFirstShelf) { _, canPin in
                        if !canPin {
                            focus.pinnedCard = nil
                        }
                    }
                    .background {
                        HomeFocusFollower(focus: focus, pinsFirstShelf: layout.pinsFirstShelf) {
                            withAnimation(.easeOut(duration: 0.32)) {
                                scrollProxy.scrollTo(Self.topAnchorID, anchor: .top)
                            }
                        }
                    }
                }
            }
        }
        .modifier(HomeRoomSource(
            focus: focus,
            candidates: layout.candidates,
            fallbackBackdrop: layout.fallback.flatMap { heroContent(for: $0).flatMap { $0.backdropPath ?? $0.posterPath } }
        ))
        .task(id: "\(libraries.map(\.id).joined(separator: ","))|\(router.libraryRefreshEpoch)") {
            await loadHome()
        }
        .onDisappear {
            Task { await feed.finishRemoval(client: session.client, onFinished: removalFinished) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            Task { await feed.finishRemoval(client: session.client, onFinished: removalFinished) }
        }
        .onChange(of: combineNextUp) { _, _ in
            prunePinnedFocusIfNeeded()
            syncTopShelf()
        }
    }

    // MARK: - Hero, Shelves, Cards & Empty State

    private func hero(_ layout: Layout) -> some View {
        HomeHero(
            focus: focus,
            candidates: layout.candidates,
            fallback: layout.candidates.isEmpty ? layout.fallback.flatMap(heroContent(for:)) : nil,
            primaryFocus: heroFocus,
            makeContent: { makeHero(from: $0) },
            onPrimaryAction: playOrOpen,
            onDetailsAction: { navigate($0.detailDestination) }
        )
    }

    /// What the hero shows when nothing is in progress.
    private func heroContent(for fallback: HomeFallbackFeature) -> HeroBannerContent? {
        switch fallback {
        case let .pick(item):
            makeHero(
                from: HomeUpNextItem(item: item, progress: nil, lastPlayedAt: item.createdAt, isNextUp: false),
                reason: HomeFallbackFeature.pickReason
            )
        case let .recent(entry, libraryName):
            makeHero(from: entry, libraryName: libraryName)
        }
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

    @ViewBuilder
    private func upNextCard(_ entry: HomeUpNextItem, isPinnedToHero: Bool) -> some View {
        let item = entry.item
        let key = HomeFocus.key(entry)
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

        let isRemoved = feed.pendingRemoval?.item.id == item.id

        LuneBackdropCard(
            title: isRemoved ? "Removed" : cardTitle,
            subtitle: isRemoved ? "Press Select to undo" : cardSub,
            episodeCode: isRemoved ? nil : epCode,
            artworkPath: item.backdropURL ?? item.posterURL,
            progress: entry.progress?.fractionCompleted,
            trailingBadge: entry.isNextUp ? "Up next" : timeLabel,
            width: Self.upNextCardWidth,
            height: Self.upNextCardHeight,
            onFocusChange: { focus.cardFocusChanged(key, $0, isPinnedToHero: isPinnedToHero) }
        ) {
            if isRemoved {
                feed.undoRemoval()
            } else {
                navigate(.item(id: item.id))
            }
        }
        .opacity(isRemoved ? 0.55 : 1)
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
                removeFromUpNext(entry)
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
                    // Through the shell, so the sidebar's libraries come back too.
                    router.notifyLibraryMutation()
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
            backdropPath: item.backdropURL,
            posterPath: item.posterURL,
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
                backdropPath: series.backdropURL,
                posterPath: series.posterURL,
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
                backdropPath: item.backdropURL,
                posterPath: item.posterURL,
                primaryLabel: "Play",
                primarySystemImage: "play.fill",
                playbackRequest: PlaybackLaunchRequest(itemID: item.id, title: item.title),
                detailDestination: .item(id: item.id)
            )
        }
    }

    // MARK: - Parallel Data Loading

    private func loadHome() async {
        let upNextIsFresh = await feed.load(client: session.client, libraries: libraries)
        guard !Task.isCancelled else { return }
        prunePinnedFocusIfNeeded()
        // Only what the server just sent: a failed load must not empty the Top Shelf.
        if upNextIsFresh { syncTopShelf() }
    }

    private func prunePinnedFocusIfNeeded() {
        guard let focusedKey = focus.pinnedCard else { return }
        let stillInFirstRow = !showWatchTogetherInvites
            && (upNextRows.first?.entries.contains { HomeFocus.key($0) == focusedKey } ?? false)
        if !stillInFirstRow {
            focus.pinnedCard = nil
        }
    }

    private func syncTopShelf() {
        let continueSnapshot = feed.continueItems
        let nextUpSnapshot = feed.nextUpItems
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

    // MARK: - Context Menu Mutations

    /// The card stays where it is, showing "Removed", until it can no longer be undone: focus has
    /// somewhere to be, and Select on it brings it back.
    private func removeFromUpNext(_ entry: HomeUpNextItem) {
        feed.remove(entry, client: session.client, onFinished: removalFinished)
    }

    private func removalFinished(_ failure: String?) {
        prunePinnedFocusIfNeeded()
        if let failure {
            router.showNotice(failure)
        } else {
            syncTopShelf()
            router.notifyLibraryMutation()
        }
    }

    private func removeFromWatchlist(_ item: MediaItemSummaryDTO) async {
        if let failure = await feed.removeFromWatchlist(item, client: session.client) {
            router.showNotice(failure)
        } else {
            router.notifyLibraryMutation()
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
                            .foregroundStyle(LuneColor.inkSecondary)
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
                                if let membership = await together.answerJoin(invite) {
                                    router.play(
                                        itemID: membership.room.itemID,
                                        startPositionMs: Int64(membership.expectedPositionMS())
                                    )
                                }
                            }
                        }

                        LuneSecondaryGlassButton("Decline", minHeight: 56) {
                            Task { await together.answerDecline(invite) }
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
