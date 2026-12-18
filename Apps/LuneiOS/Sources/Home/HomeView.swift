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
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var continueItems: [ContinueWatchingItemDTO]
    @State private var nextUpItems: [NextUpItemDTO]
    @State private var watchlistItems: [MediaItemSummaryDTO]
    @State private var libraryShelves: [HomeLibraryShelf]
    @State private var unwatchedPicks: [MediaItemSummaryDTO]
    @State private var isLoading: Bool
    @State private var errorMessage: String?
    @State private var didSkipInitialFetch: Bool

    init(libraries: [LibraryDTO], initialData: HomeInitialData?) {
        self.libraries = libraries
        _continueItems = State(initialValue: initialData?.continueItems ?? [])
        _nextUpItems = State(initialValue: initialData?.nextUpItems ?? [])
        _watchlistItems = State(initialValue: initialData?.watchlistItems ?? [])
        _libraryShelves = State(initialValue: initialData?.libraryShelves ?? [])
        _unwatchedPicks = State(initialValue: initialData?.unwatchedPicks ?? [])
        _isLoading = State(initialValue: initialData == nil)
        _didSkipInitialFetch = State(initialValue: initialData != nil)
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

    /// Up-next shelves in display order. Combined, the shelf is sorted by activity
    /// (`LuneClient.combineContinueWatching`), so a new episode of a caught-up show comes first.
    private var upNextRows: [UpNextRow] {
        if combineNextUp {
            let combined = LuneClient.combineContinueWatching(continueItems, nextUp: nextUpItems)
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
        HomeFallbackFeature.choose(picks: unwatchedPicks, shelves: libraryShelves)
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
            watchlist: watchlistItems,
            shelves: libraryShelves
        )
    }

    var body: some View {
        Group {
            if isLoading && hero == nil && libraryShelves.isEmpty {
                LoadingStateView(message: "Loading your universe…")
            } else if let errorMessage, hero == nil && libraryShelves.isEmpty {
                MessageStateView(
                    title: "Couldn't load Home",
                    message: errorMessage,
                    actionTitle: "Try again",
                    action: { Task { await loadHome() } }
                )
            } else if hero == nil && libraryShelves.allSatisfy(\.entries.isEmpty) && watchlistItems.isEmpty {
                MessageStateView(
                    title: "Your library is ready",
                    message: "Add movies, shows or anime to your Lune server to start watching.",
                    actionTitle: "Refresh",
                    action: { Task { await loadHome() } }
                )
            } else {
                content
            }
        }
        .background { LuneAmbientBackground().ignoresSafeArea() }
        // The room takes the hero's picture.
        .luneAmbientSource(hero?.backdropPath)
        .navigationTitle("Home")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar { AccountToolbarItem() }
        .task(id: "\(libraries.map(\.id).joined(separator: ","))|\(router.libraryRefreshEpoch)") {
            if didSkipInitialFetch {
                didSkipInitialFetch = false
                return
            }
            await loadHome()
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
                    MediaShelf(title: "My Watchlist") {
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
                Task { await removeFromUpNext(entry) }
            } label: {
                Label(
                    entry.isNextUp ? "Remove from Next up" : "Remove from Continue watching",
                    systemImage: "xmark.circle"
                )
            }
        }
    }

    // MARK: - Loading

    static func preload(client: LuneClient) async -> HomeInitialData {
        let targetLibraries = (try? await client.libraries()) ?? []
        async let fetchedContinue = (try? await client.continueWatching(limit: 20)) ?? []
        async let fetchedNextUp = (try? await client.nextUp(limit: 20)) ?? []
        async let fetchedWatchlist = (try? await client.watchlist(limit: 20))?.items ?? []
        async let fetchedPicks = HomeUnwatchedPicks.fetch(client: client)
        let shelves = await fetchShelves(for: targetLibraries, client: client, fallback: [:])
        return HomeInitialData(
            libraries: targetLibraries,
            continueItems: await fetchedContinue,
            nextUpItems: await fetchedNextUp,
            watchlistItems: await fetchedWatchlist,
            libraryShelves: shelves,
            unwatchedPicks: await fetchedPicks ?? []
        )
    }

    private static func fetchShelves(
        for libraries: [LibraryDTO],
        client: LuneClient,
        fallback: [String: [RecentlyAddedEntryDTO]]
    ) async -> [HomeLibraryShelf] {
        await withTaskGroup(of: (Int, HomeLibraryShelf).self) { group in
            for (index, library) in libraries.enumerated() {
                let previous = fallback[library.id] ?? []
                group.addTask {
                    // Keep the existing shelf on a transient fetch error rather than blanking it.
                    let entries = (try? await client.recentlyAdded(libraryID: library.id, limit: 15)) ?? previous
                    return (index, HomeLibraryShelf(library: library, entries: entries))
                }
            }
            var indexed: [(Int, HomeLibraryShelf)] = []
            for await result in group { indexed.append(result) }
            return indexed.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private func loadHome() async {
        isLoading = true
        errorMessage = nil
        let client = session.client
        let previous = Dictionary(uniqueKeysWithValues: libraryShelves.map { ($0.library.id, $0.entries) })
        let targetLibraries = libraries.isEmpty ? ((try? await client.libraries()) ?? []) : libraries

        async let fetchedContinue = try? await client.continueWatching(limit: 20)
        async let fetchedNextUp = try? await client.nextUp(limit: 20)
        async let fetchedWatchlist = try? await client.watchlist(limit: 20)
        async let fetchedPicks = HomeUnwatchedPicks.fetch(client: client)
        let shelves = await Self.fetchShelves(for: targetLibraries, client: client, fallback: previous)
        let (cont, next, watch, picks) = await (fetchedContinue, fetchedNextUp, fetchedWatchlist, fetchedPicks)

        guard !Task.isCancelled else { return }
        if let cont { continueItems = cont }
        if let next { nextUpItems = next }
        if let watch { watchlistItems = watch.items }
        // A failed picks request keeps the last picks rather than swapping the hero.
        if let picks { unwatchedPicks = picks }
        if cont == nil && next == nil && watch == nil && shelves.allSatisfy(\.entries.isEmpty) {
            errorMessage = "Lune couldn't reach your server. Check your connection and try again."
        }
        libraryShelves = shelves
        isLoading = false
    }

    // MARK: - Mutations

    /// Removes a Continue Watching / Next Up card. Clearing an episode's progress alone would bring
    /// its series straight back as Next Up, so episodes also hide the series from Next Up until one
    /// of its episodes is played again (matches lune-web and tvOS).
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
            router.notifyLibraryMutation()
        } catch {
            // Leave the card in place on a transient failure.
        }
    }

    private func removeFromWatchlist(itemID: String) async {
        do {
            try await session.client.removeFromWatchlist(itemID: itemID)
            watchlistItems.removeAll { $0.id == itemID }
            router.notifyLibraryMutation()
        } catch {}
    }
}

// MARK: - Recently Added Card

/// A Recently Added entry: a batch of new episodes shows the series poster with "N New Episodes";
/// a single item is titled by its series for an episode with `S01E05 · Title`. Both show the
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
