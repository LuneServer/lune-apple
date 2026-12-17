import SwiftUI
import LuneKit
import LuneUI

/// A library's Recently Added grid (Home's "See All"): the server-built cards, which group new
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
                    title: "Couldn't Load Recently Added",
                    message: errorMessage,
                    systemImage: "exclamationmark.triangle",
                    actionTitle: "Try Again"
                ) {
                    Task { await load() }
                }
            } else if entries.isEmpty {
                MessageStateView(
                    title: "Nothing New",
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
        .navigationSubtitle("Recently Added")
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
            if !Task.isCancelled { errorMessage = error.localizedDescription }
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
    @State private var entries: [CatalogEntry] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    private var clientKind: LuneClient.LocalDiscoverKind {
        switch kind {
        case .genre: return .genre
        case .person: return .person
        case .studio: return .studio
        }
    }

    var body: some View {
        Group {
            if isLoading && entries.isEmpty {
                LoadingStateView()
            } else if let errorMessage, entries.isEmpty {
                MessageStateView(
                    title: "Couldn't Load \(value)",
                    message: errorMessage,
                    systemImage: "exclamationmark.triangle",
                    actionTitle: "Try Again"
                ) {
                    Task { await load() }
                }
            } else if entries.isEmpty {
                MessageStateView(
                    title: "No Titles",
                    message: "Nothing in your libraries matches \(kind.label.lowercased()) \"\(value)\".",
                    systemImage: "magnifyingglass"
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                        ForEach(entries) { entry in
                            CatalogEntryCard(entry: entry)
                        }
                    }
                    .padding(.horizontal, layout.horizontalInset)
                    .padding(.vertical, 8)
                }
            }
        }
        .background(LuneColor.canvas.ignoresSafeArea())
        .navigationTitle(value)
        .navigationSubtitle(kind.label)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(LibrarySortOption.allCases, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .task(id: "\(kind.rawValue)|\(value)|\(sort.rawValue)|\(session.primaryRatingSource.rawValue)") {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            let result = try await session.client.discoverLocal(kind: clientKind, value: value, sort: sort.rawValue, limit: 80)
            entries = result.series.map { .series($0) } + result.items.map { .item($0) }
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
        isLoading = false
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

    private var layout: LuneLayout { LuneLayout(sizeClass) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: layout.sectionSpacing) {
                if trimmedQuery.isEmpty {
                    suggestions
                } else if let errorMessage {
                    MessageStateView(title: "Search Failed", message: errorMessage, systemImage: "exclamationmark.triangle")
                        .padding(.top, 60)
                } else if hasSearched && seriesResults.isEmpty && itemResults.isEmpty && !isSearching {
                    MessageStateView(
                        title: "No Results for \"\(trimmedQuery)\"",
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
        .task(id: trimmedQuery) {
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
            resultSection(title: "Movies & Episodes", count: itemResults.count) {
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
            Text("Explore Your Library")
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
                Text("BROWSE BY GENRE")
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(LuneColor.inkSecondary)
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
            if !Task.isCancelled, !error.isCancellation { errorMessage = error.localizedDescription }
        }
        isSearching = false
    }
}

extension Error {
    /// `CancellationError` or a cancelled `URLSession` task: neither is a failure to show.
    var isCancellation: Bool {
        if self is CancellationError { return true }
        if let urlError = self as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}
