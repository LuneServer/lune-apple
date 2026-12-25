import SwiftUI
import LuneKit
import LuneUI

/// Home: hero (the first up-next title, else an unwatched pick or the newest addition), Continue
/// Watching / Next Up, My Watchlist and per-library Recently Added shelves, loaded in parallel.
/// Nothing appears twice: each row below the up-next rows leaves out what the hero and the rows
/// above it show (`HomeRows`), matching an episode to its series.
struct HomeView: View {
    let libraries: [LibraryDTO]

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass


    @State private var feed: HomeFeed

    init(libraries: [LibraryDTO], initialData: HomeInitialData?) {
        self.libraries = libraries
        _feed = State(initialValue: HomeFeed(initial: initialData))
    }

    private struct UpNextRow: Identifiable {
        let title: String
        let entries: [HomeUpNextItem]
        var id: String { title }
    }

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    private var combineNextUp: Bool {
        session.currentUser?.preferences.combineNextUp ?? true
    }

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    /// Hidden while its removal can still be undone.
    private func isPendingRemoval(_ item: MediaItemSummaryDTO) -> Bool {
        feed.pendingRemoval.map { HomeFeed.goesWith($0, item) } ?? false
    }

    private var continueWatchingEntries: [HomeUpNextItem] {
        feed.continueItems.filter { !isPendingRemoval($0.item) }.map { entry in
            HomeUpNextItem(
                item: entry.item,
                progress: entry.progress,
                lastPlayedAt: entry.progress.lastPlayedAt ?? entry.item.createdAt,
                isNextUp: false
            )
        }
    }

    private var nextUpEntries: [HomeUpNextItem] {
        feed.nextUpItems.filter { !isPendingRemoval($0.item) }.map { entry in
            HomeUpNextItem(item: entry.item, progress: nil, lastPlayedAt: entry.lastPlayedAt, isNextUp: true)
        }
    }

    /// Up-next shelves in display order. Combined, the shelf is sorted by activity
    /// (`LuneClient.combineContinueWatching`), so a new episode of a caught-up show comes first.
    private var upNextRows: [UpNextRow] {
        if combineNextUp {
            let combined = LuneClient.combineContinueWatching(
                feed.continueItems.filter { !isPendingRemoval($0.item) },
                nextUp: feed.nextUpItems.filter { !isPendingRemoval($0.item) }
            )
            return combined.isEmpty ? [] : [UpNextRow(title: "Continue watching", entries: combined)]
        }
        var rows: [UpNextRow] = []
        if !continueWatchingEntries.isEmpty {
            rows.append(UpNextRow(title: "Continue watching", entries: continueWatchingEntries))
        }
        if !nextUpEntries.isEmpty {
            rows.append(UpNextRow(title: "Next up", entries: nextUpEntries))
        }
        return rows
    }

    /// The hero's title when nothing is in progress: an unwatched pick, else the newest arrival.
    private var fallbackFeature: HomeFallbackFeature? {
        HomeFallbackFeature.choose(picks: feed.unwatchedPicks, shelves: feed.libraryShelves)
    }

    private var hero: HomeHeroContent? {
        if let first = upNextRows.first?.entries.first {
            return HomeHeroContent(entry: first, sources: session.activeRatingSources)
        }
        switch fallbackFeature {
        case let .pick(item):
            return HomeHeroContent(pick: item, sources: session.activeRatingSources)
        case let .recent(entry, libraryName):
            return HomeHeroContent(entry: entry, libraryName: libraryName, sources: session.activeRatingSources)
        case nil:
            return nil
        }
    }

    /// Watchlist and Recently Added with whatever the hero and up-next rows show left out.
    private var dedupedRows: HomeRows {
        HomeRows(
            upNext: upNextRows.flatMap(\.entries),
            fallback: fallbackFeature,
            watchlist: feed.watchlistItems,
            shelves: feed.libraryShelves
        )
    }

    var body: some View {
        Group {
            if feed.isLoading && hero == nil {
                LoadingStateView(message: "Loading your universe…")
            } else if let errorMessage = feed.errorMessage, hero == nil {
                MessageStateView(
                    title: "Couldn't load Home",
                    message: errorMessage,
                    actionTitle: "Try again",
                    action: { router.notifyLibraryMutation() }
                )
            } else if hero == nil && feed.libraryShelves.allSatisfy(\.entries.isEmpty) && feed.watchlistItems.isEmpty {
                MessageStateView(
                    title: "Your library is ready",
                    message: "Add movies, shows or anime to your Lune server to start watching.",
                    actionTitle: "Refresh",
                    action: { router.notifyLibraryMutation() }
                )
            } else {
                content
            }
        }
        .background { LuneAmbientBackground().ignoresSafeArea() }
        // The room takes the hero's picture.
        .luneAmbientSource(hero.flatMap { $0.backdropPath ?? $0.posterPath })
        .navigationTitle("Home")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar { AccountToolbarItem() }
        .task(id: "\(libraries.map(\.id).joined(separator: ","))|\(router.libraryRefreshEpoch)") {
            await loadHome()
        }
        .onDisappear {
            Task { await feed.finishRemoval(client: session.client, onFinished: removalFinished) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            Task { await feed.finishRemoval(client: session.client, onFinished: removalFinished) }
        }
    }

    private var content: some View {
        let rows = dedupedRows
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: layout.sectionSpacing) {
                if let hero {
                    HomeHeroView(
                        content: hero,
                        onPrimary: { playOrOpen(hero) },
                        onDetails: { navigate(hero.detailDestination) }
                    )
                }

                ForEach(upNextRows) { row in
                    MediaShelf(title: row.title) {
                        ForEach(row.entries) { entry in
                            upNextCard(entry)
                        }
                    }
                }

                if !rows.watchlist.isEmpty {
                    MediaShelf(title: "My watchlist") {
                        ForEach(rows.watchlist) { item in
                            Button {
                                navigate(.item(id: item.id))
                            } label: {
                                PosterCard(
                                    title: LuneShellFormat.cardTitle(for: item),
                                    subtitle: LuneShellFormat.cardSubtitle(for: item),
                                    artworkPath: item.posterURL,
                                    badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources),
                                    width: layout.posterWidth
                                )
                            }
                            .buttonStyle(.plain)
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
                        MediaShelf(
                            title: "Recently added in \(shelf.library.name)",
                            seeAllAction: { navigate(.recent(libraryID: shelf.library.id, name: shelf.library.name)) }
                        ) {
                            ForEach(shelf.entries) { entry in
                                RecentEntryCard(entry: entry, width: layout.posterWidth)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 32)
        }
        .refreshable {
            await loadHome()
        }
    }

    private func playOrOpen(_ hero: HomeHeroContent) {
        if let request = hero.playbackRequest {
            router.activePlayback = request
        } else {
            navigate(hero.detailDestination)
        }
    }

    @ViewBuilder
    private func upNextCard(_ entry: HomeUpNextItem) -> some View {
        let item = entry.item
        // Continue Watching shows the time left rather than the full runtime.
        let timeLabel = LuneShellFormat.formatRemaining(progress: entry.progress, itemDurationMS: item.durationMS)
            ?? LuneShellFormat.formatDuration(ms: item.durationMS)
        Button {
            navigate(.item(id: item.id))
        } label: {
            BackdropCard(
                title: LuneShellFormat.cardTitle(for: item),
                subtitle: item.kind == "episode" ? LuneShellFormat.recentCardSubtitle(for: item) : timeLabel,
                artworkPath: item.backdropURL ?? item.posterURL,
                progress: entry.progress?.fractionCompleted,
                trailingBadge: entry.isNextUp ? "Up next" : timeLabel,
                width: layout.backdropWidth
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                router.play(
                    itemID: item.id,
                    title: LuneShellFormat.cardTitle(for: item),
                    startPositionMs: entry.progress?.positionMS
                )
            } label: {
                Label(entry.progress != nil ? "Resume" : "Play", systemImage: "play.fill")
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

    // MARK: - Loading

    private func loadHome() async {
        await feed.load(client: session.client, libraries: libraries)
    }

    // MARK: - Mutations

    /// The card goes at once; the server is told when the Undo offer runs out.
    private func removeFromUpNext(_ entry: HomeUpNextItem) {
        withAnimation(.easeOut(duration: 0.2)) {
            feed.remove(entry, client: session.client, onFinished: removalFinished)
        }
        router.notice = AppNotice(
            text: "Removed \(LuneShellFormat.cardTitle(for: entry.item))",
            actionTitle: "Undo",
            action: { withAnimation(.easeOut(duration: 0.2)) { feed.undoRemoval() } },
            seconds: HomeFeed.undoSeconds
        )
    }

    private func removalFinished(_ failure: String?) {
        if feed.pendingRemoval == nil, router.notice?.actionTitle != nil { router.notice = nil }
        if let failure {
            router.showNotice(failure)
        } else {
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
}

// MARK: - Recently Added Card

/// A Recently Added entry: a batch of new episodes shows the series poster with "N New Episodes";
/// a single item is titled by its series for an episode with `S1 E5 · Title`. Both show the
/// watched check when `watched` is true. Same rules as tvOS and lune-web.
struct RecentEntryCard: View {
    let entry: RecentlyAddedEntryDTO
    let width: CGFloat?

    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    var body: some View {
        switch entry {
        case let .series(series, newEpisodeCount, _, _, watched):
            Button {
                navigate(.series(libraryID: series.libraryID, title: series.title))
            } label: {
                card(
                    title: series.title,
                    subtitle: LuneShellFormat.newEpisodesSubtitle(count: newEpisodeCount),
                    artwork: series.posterURL,
                    badges: LuneShellFormat.posterBadges(for: series, enabled: enabledBadges, sources: session.activeRatingSources),
                    watched: watched
                )
            }
            .buttonStyle(.plain)
        case let .item(item, _, watched):
            Button {
                navigate(.item(id: item.id))
            } label: {
                card(
                    title: LuneShellFormat.cardTitle(for: item),
                    subtitle: LuneShellFormat.recentCardSubtitle(for: item),
                    artwork: item.posterURL,
                    badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources),
                    watched: watched
                )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func card(title: String, subtitle: String?, artwork: String?, badges: [LunePosterBadgeItem], watched: Bool) -> some View {
        if let width {
            PosterCard(title: title, subtitle: subtitle, artworkPath: artwork, badges: badges, isWatched: watched, width: width)
        } else {
            FlexiblePosterCard(title: title, subtitle: subtitle, artworkPath: artwork, badges: badges, isWatched: watched)
        }
    }
}
