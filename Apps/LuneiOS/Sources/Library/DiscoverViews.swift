import SwiftUI
import LuneKit
import LuneUI

/// A library's Recently Added grid (Home's "See all"): the server-built cards, which group new
/// episodes of one series into a single card.
struct RecentLibraryView: View {
    let libraryID: String
    let libraryName: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var entries: [RecentlyAddedEntryDTO] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    var body: some View {
        Group {
            if isLoading && entries.isEmpty {
                LoadingStateView()
            } else if let errorMessage, entries.isEmpty {
                MessageStateView(
                    title: "Couldn't load recently added",
                    message: errorMessage,
                    systemImage: "exclamationmark.triangle",
                    actionTitle: "Try again"
                ) {
                    Task { await load() }
                }
            } else if entries.isEmpty {
                MessageStateView(
                    title: "Nothing new",
                    message: "Titles added to \(libraryName) appear here.",
                    systemImage: "sparkles"
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                        ForEach(entries) { entry in
                            RecentEntryCard(entry: entry, width: nil)
                        }
                    }
                    .padding(.horizontal, layout.horizontalInset)
                    .padding(.vertical, 8)
                }
                .refreshable { await load() }
            }
        }
        .background(LuneColor.canvas.ignoresSafeArea())
        .navigationTitle(libraryName)
        .navigationSubtitle("Recently added")
        .task(id: "\(libraryID)::\(router.libraryRefreshEpoch)") {
            await load()
        }
    }

    private func load() async {
        if entries.isEmpty { isLoading = true }
        errorMessage = nil
        do {
            entries = try await session.client.recentlyAdded(libraryID: libraryID, limit: 30)
        } catch {
            if !Task.isCancelled { errorMessage = error.plainMessage }
        }
        isLoading = false
    }
}

/// Every title across the user's libraries that matches a genre, person or studio.
struct DiscoverView: View {
    let kind: DiscoverFilterKind
    let value: String

    @Environment(AuthSession.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var sort: LibrarySortOption = .title
    @State private var model = DiscoverListModel()

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    var body: some View {
        Group {
            if model.isLoading && model.entries.isEmpty {
                LoadingStateView()
            } else if let errorMessage = model.errorMessage, model.entries.isEmpty {
                MessageStateView(
                    title: "Couldn't load \(value)",
                    message: errorMessage,
                    systemImage: "exclamationmark.triangle",
                    actionTitle: "Try again"
                ) {
                    Task { await load() }
                }
            } else if model.entries.isEmpty {
                MessageStateView(
                    title: "No titles found",
                    message: "Nothing in your libraries matches \(kind.label.lowercased()) \"\(value)\".",
                    systemImage: "magnifyingglass"
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                        ForEach(model.entries) { entry in
                            CatalogEntryCard(entry: entry)
                                .onAppear {
                                    guard model.hasMore else { return }
                                    Task { await model.loadMoreIfNeeded(after: entry, client: session.client) }
                                }
                        }
                    }
                    .padding(.horizontal, layout.horizontalInset)
                    .padding(.vertical, 8)
                    .replacingTitles(model.isReplacing)

                    if model.hasMore {
                        LoadMoreFooter(isLoading: model.isLoadingMore, failed: model.loadMoreFailed) {
                            Task { await model.loadMore(client: session.client) }
                        }
                    }
                }
            }
        }
        .background(LuneColor.canvas.ignoresSafeArea())
        .navigationTitle(value)
        .navigationSubtitle(kind.label)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort by", selection: $sort) {
                        ForEach(LibrarySortOption.allCases, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .task(id: loadKey) {
            await load()
        }
    }

    private func load() async {
        await model.load(kind: kind, value: value, sort: sort, key: loadKey, client: session.client)
    }

    private var loadKey: String {
        "\(kind.rawValue)|\(value)|\(sort.rawValue)|\(session.primaryRatingSource.rawValue)"
    }
}

// MARK: - Search

/// Search across every library (280 ms debounce, like tvOS). With an empty query it suggests
/// genres merged from every library's facets.
struct SearchView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Owned by the Search tab, whose navigation stack carries `.searchable`: iOS 26 only puts a
    /// search-role tab's field in the tab bar when it's attached there.
    @Binding var query: String
    @State private var seriesResults: [SeriesSummaryDTO] = []
    @State private var itemResults: [MediaItemSummaryDTO] = []
    @State private var suggestedGenres: [String] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?
    /// Bumped by Try again.
    @State private var attempt = 0

    private var layout: LuneLayout { LuneLayout(sizeClass) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: layout.sectionSpacing) {
                if trimmedQuery.isEmpty {
                    suggestions
                } else if let errorMessage {
                    MessageStateView(
                        title: "Search failed",
                        message: errorMessage,
                        systemImage: "exclamationmark.triangle",
                        actionTitle: "Try again"
                    ) {
                        attempt += 1
                    }
                    .padding(.top, 60)
                } else if hasSearched && seriesResults.isEmpty && itemResults.isEmpty && !isSearching {
                    MessageStateView(
                        title: "No results for \"\(trimmedQuery)\"",
                        message: "Try another title, original title, or browse by genre."
                    )
                    .padding(.top, 60)
                } else {
                    results
                }
            }
            .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.immediately)
        .background { LuneAmbientBackground().ignoresSafeArea() }
        // The room takes the first result's poster.
        .luneAmbientSource(trimmedQuery.isEmpty ? nil : (seriesResults.first?.posterURL ?? itemResults.first?.posterURL))
        .navigationTitle("Search")
        .toolbar { AccountToolbarItem() }
        .overlay(alignment: .top) {
            if isSearching && seriesResults.isEmpty && itemResults.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Searching for \"\(trimmedQuery)\"…")
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
                .padding(.top, 60)
            }
        }
        .task(id: SearchKey(term: trimmedQuery, attempt: attempt)) {
            await performDebouncedSearch(for: trimmedQuery)
        }
        .task {
            await loadSuggestedGenres()
        }
    }

    @ViewBuilder
    private var results: some View {
        if !seriesResults.isEmpty {
            resultSection(title: "Series", count: seriesResults.count) {
                ForEach(seriesResults) { series in
                    SeriesPosterButton(series: series)
                }
            }
        }
        if !itemResults.isEmpty {
            resultSection(title: "Movies & episodes", count: itemResults.count) {
                ForEach(itemResults) { item in
                    ItemPosterButton(item: item)
                }
            }
        }
    }

    private func resultSection<Content: View>(title: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(LuneFont.sectionTitle)
                    .foregroundStyle(LuneColor.ink)
                Text("\(count)")
                    .font(LuneFont.cardSubtitle)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .luneTabular()
            }
            LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                content()
            }
        }
        .padding(.horizontal, layout.horizontalInset)
    }

    /// The empty search page, worded like the Apple TV: Explore Your Library, then genres.
    @ViewBuilder
    private var suggestions: some View {
        VStack(spacing: 10) {
            LuneHorizonMark(size: 44)
            Text("Explore your library")
                .font(.title3.weight(.semibold))
                .foregroundStyle(LuneColor.ink)
            Text("Type or dictate a title to search across all your libraries.")
                .font(.subheadline)
                .foregroundStyle(LuneColor.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, layout.horizontalInset)
        .padding(.top, 24)

        if !suggestedGenres.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Browse by genre")
                    .font(.headline)
                    .foregroundStyle(LuneColor.ink)
                    .accessibilityAddTraits(.isHeader)
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(suggestedGenres, id: \.self) { genre in
                        Button(genre) {
                            navigate(.discover(kind: .genre, value: genre))
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
            .padding(.horizontal, layout.horizontalInset)
        }
    }

    private func loadSuggestedGenres() async {
        guard suggestedGenres.isEmpty else { return }
        let client = session.client
        guard let libraries = try? await client.libraries() else { return }
        let allGenres = await withTaskGroup(of: [String].self) { group in
            for library in libraries {
                group.addTask { (try? await client.libraryFacets(libraryID: library.id).genres) ?? [] }
            }
            var merged = Set<String>()
            for await genres in group { merged.formUnion(genres) }
            return merged.sorted()
        }
        suggestedGenres = Array(allGenres.prefix(24))
    }

    private func performDebouncedSearch(for term: String) async {
        guard !term.isEmpty else {
            seriesResults = []
            itemResults = []
            hasSearched = false
            errorMessage = nil
            isSearching = false
            return
        }
        isSearching = true
        errorMessage = nil
        // Debounce keystrokes so FTS5 queries stay snappy.
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        do {
            let result = try await session.client.search(query: term, limit: 40)
            guard !Task.isCancelled else { return }
            seriesResults = result.series
            itemResults = result.items
            hasSearched = true
        } catch {
            if !Task.isCancelled, !error.isCancellation {
                seriesResults = []
                itemResults = []
                hasSearched = false
                errorMessage = error.plainMessage
            }
        }
        isSearching = false
    }
}
