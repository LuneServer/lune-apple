import Foundation
import Observation
import LuneKit

/// What Home shows and how it loads, for both apps. A request that fails keeps what is already on
/// screen; Home only says it couldn't load when it has nothing to show.
@Observable
@MainActor
final class HomeFeed {
    private(set) var continueItems: [ContinueWatchingItemDTO] = []
    private(set) var nextUpItems: [NextUpItemDTO] = []
    private(set) var watchlistItems: [MediaItemSummaryDTO] = []
    private(set) var libraryShelves: [HomeLibraryShelf] = []
    private(set) var unwatchedPicks: [MediaItemSummaryDTO] = []
    private(set) var isLoading = true
    private(set) var errorMessage: String?
    /// The up-next card just removed, for as long as it can still be undone. Nothing has been sent
    /// to the server yet (the same as lune-web).
    private(set) var pendingRemoval: HomeUpNextItem?

    /// How long a removal can be undone.
    static let undoSeconds: Double = 6

    /// What launch already fetched, so the first `load` doesn't ask again.
    @ObservationIgnored private var preloaded: HomeInitialData?
    @ObservationIgnored private var removalTask: Task<Void, Never>?

    init(initial: HomeInitialData?) {
        guard let initial else { return }
        preloaded = initial
        continueItems = initial.continueItems ?? []
        nextUpItems = initial.nextUpItems ?? []
        isLoading = continueItems.isEmpty && nextUpItems.isEmpty
    }

    /// Continue Watching and Next Up for launch. The other rows follow once Home is on screen, so
    /// one slow library doesn't hold the splash.
    static func preload(client: LuneClient) async -> HomeInitialData {
        async let libraries = try? await client.libraries()
        async let continueItems = try? await client.continueWatching(limit: 20)
        async let nextUpItems = try? await client.nextUp(limit: 20)
        return await HomeInitialData(libraries: libraries, continueItems: continueItems, nextUpItems: nextUpItems)
    }

    var upNextIsEmpty: Bool { continueItems.isEmpty && nextUpItems.isEmpty }

    /// Loads Home. Returns whether Continue Watching and Next Up are both fresh from the server.
    @discardableResult
    func load(client: LuneClient, libraries: [LibraryDTO]) async -> Bool {
        let first = preloaded
        preloaded = nil
        let isFirstLoad = libraryShelves.isEmpty && watchlistItems.isEmpty
        if first == nil, upNextIsEmpty, isFirstLoad { isLoading = true }
        errorMessage = nil

        async let fetchedLibraries: [LibraryDTO]? = libraries.isEmpty ? try? await client.libraries() : libraries
        async let fetchedContinue = Self.unless(first?.continueItems) { try await client.continueWatching(limit: 20) }
        async let fetchedNextUp = Self.unless(first?.nextUpItems) { try await client.nextUp(limit: 20) }
        async let fetchedWatchlist = try? await client.watchlist(limit: 20)
        async let fetchedPicks = HomeUnwatchedPicks.fetch(client: client)

        let (cont, next, watch, picks) = await (fetchedContinue, fetchedNextUp, fetchedWatchlist, fetchedPicks)
        guard !Task.isCancelled else {
            if let first { preloaded = first }
            return false
        }
        // Only what changed is set, so an unchanged refresh redraws nothing.
        if let cont, cont != continueItems { continueItems = cont }
        if let next, next != nextUpItems { nextUpItems = next }
        if let watch, watch.items != watchlistItems { watchlistItems = watch.items }
        // A failed picks request keeps the last picks rather than swapping the hero.
        if let picks, picks != unwatchedPicks { unwatchedPicks = picks }

        let shelvesLoaded = await loadShelves(
            for: await fetchedLibraries,
            client: client,
            showsEachAsItArrives: isFirstLoad && !(upNextIsEmpty && unwatchedPicks.isEmpty)
        )
        guard !Task.isCancelled else { return false }
        if cont == nil, next == nil, watch == nil, !shelvesLoaded,
           upNextIsEmpty, watchlistItems.isEmpty, unwatchedPicks.isEmpty, libraryShelves.allSatisfy(\.entries.isEmpty) {
            errorMessage = PlainMessages.cannotReachServer
        }
        isLoading = false
        return cont != nil && next != nil
    }

    /// Each library's Recently Added. A shelf that fails keeps its last entries. While Home is first
    /// filling, shelves are added in order from the top, so nothing already there moves.
    private func loadShelves(for libraries: [LibraryDTO]?, client: LuneClient, showsEachAsItArrives: Bool) async -> Bool {
        guard let libraries else { return false }
        let previous = Dictionary(libraryShelves.map { ($0.library.id, $0.entries) }, uniquingKeysWith: { first, _ in first })
        return await withTaskGroup(of: (Int, [RecentlyAddedEntryDTO]?).self) { group in
            for (index, library) in libraries.enumerated() {
                group.addTask { (index, try? await client.recentlyAdded(libraryID: library.id, limit: 15)) }
            }
            var arrived: [Int: HomeLibraryShelf] = [:]
            var anyLoaded = false
            for await (index, entries) in group {
                let library = libraries[index]
                anyLoaded = anyLoaded || entries != nil
                arrived[index] = HomeLibraryShelf(library: library, entries: entries ?? previous[library.id] ?? [])
                if showsEachAsItArrives, !Task.isCancelled {
                    let ready = libraries.indices.prefix { arrived[$0] != nil }.compactMap { arrived[$0] }
                    if ready.count > libraryShelves.count { libraryShelves = ready }
                }
            }
            if !Task.isCancelled {
                let all = libraries.indices.compactMap { arrived[$0] }
                if all != libraryShelves { libraryShelves = all }
            }
            return anyLoaded
        }
    }

    private nonisolated static func unless<T: Sendable>(
        _ known: T?,
        _ fetch: @Sendable () async throws -> T
    ) async -> T? {
        if let known { return known }
        return try? await fetch()
    }

    // MARK: - Removing

    /// Takes an up-next card away, sending it to the server only once it can no longer be undone.
    /// `onFinished` gets what went wrong, or nil when it was removed.
    func remove(_ entry: HomeUpNextItem, client: LuneClient, onFinished: @escaping @MainActor (String?) -> Void) {
        let earlier = pendingRemoval
        removalTask?.cancel()
        if let earlier, earlier != entry {
            // One Undo at a time: the one before is final now.
            Task { onFinished(await commit(earlier, client: client)) }
        }
        pendingRemoval = entry
        removalTask = Task {
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            guard !Task.isCancelled else { return }
            await finishRemoval(client: client, onFinished: onFinished)
        }
    }

    func undoRemoval() {
        removalTask?.cancel()
        pendingRemoval = nil
    }

    /// Sends a waiting removal now: Home is going away or the app is closing.
    func finishRemoval(client: LuneClient, onFinished: @escaping @MainActor (String?) -> Void) async {
        guard let entry = pendingRemoval else { return }
        removalTask?.cancel()
        // Not in the cancelled task, which would cancel the request too.
        let failure = await Task { await commit(entry, client: client) }.value
        if pendingRemoval == entry { pendingRemoval = nil }
        onFinished(failure)
    }

    /// Clearing an episode's progress alone would bring its series straight back as Next Up, so
    /// episodes also hide the series from Next Up until one of its episodes is played again
    /// (matches lune-web).
    private func commit(_ entry: HomeUpNextItem, client: LuneClient) async -> String? {
        let item = entry.item
        do {
            if continueItems.contains(where: { $0.item.id == item.id }) {
                try await client.clearProgress(itemID: item.id)
            }
            if Self.seriesKey(of: item) != nil {
                try await client.hideNextUp(itemID: item.id)
            }
            continueItems.removeAll { $0.item.id == item.id }
            nextUpItems.removeAll { Self.goesWith(entry, $0.item) }
            return nil
        } catch {
            return "Couldn’t remove \(item.seriesTitle ?? item.title). \(error.plainMessage ?? "Try again.")"
        }
    }

    private static func seriesKey(of item: MediaItemSummaryDTO) -> String? {
        guard item.kind == "episode", let title = item.seriesTitle?.lowercased(), !title.isEmpty else { return nil }
        return title
    }

    /// Whether removing `entry` also takes `item` away: itself, or another episode of its series.
    static func goesWith(_ entry: HomeUpNextItem, _ item: MediaItemSummaryDTO) -> Bool {
        if item.id == entry.item.id { return true }
        guard let series = seriesKey(of: entry.item) else { return false }
        return seriesKey(of: item) == series && item.libraryID == entry.item.libraryID
    }

    /// Takes a title off the watchlist at once, and puts it back if the server refuses.
    func removeFromWatchlist(_ item: MediaItemSummaryDTO, client: LuneClient) async -> String? {
        guard let index = watchlistItems.firstIndex(where: { $0.id == item.id }) else { return nil }
        watchlistItems.remove(at: index)
        do {
            try await client.removeFromWatchlist(itemID: item.id)
            return nil
        } catch {
            if !watchlistItems.contains(where: { $0.id == item.id }) {
                watchlistItems.insert(item, at: min(index, watchlistItems.count))
            }
            return "Couldn’t remove \(item.title). \(error.plainMessage ?? "Try again.")"
        }
    }
}
