import SwiftUI
import LuneKit
import LuneUI

/// Native tvOS `.searchable` tab backed by FTS5 `/api/v1/series?q=` and `/api/v1/items?q=`,
/// with debouncing, grouped Series + Movies/Episodes shelves, and Genre quick-chips when empty.
struct SearchView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate

    @State private var query: String = ""
    @State private var seriesResults: [SeriesSummaryDTO] = []
    @State private var itemResults: [MediaItemSummaryDTO] = []
    @State private var suggestedGenres: [String] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?
    /// Bumped by Try again.
    @State private var attempt = 0

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Fixed column width (5 × 300 + 4 × 24 + 2 × 80 = 1756pt <= 1760pt tab-root safe area)
    // so genre pills never stretch if the container width changes during tabBar transitions.
    private let genreColumns = Array(
        repeating: GridItem(.fixed(300), spacing: 24),
        count: 5
    )

    var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if trimmedQuery.isEmpty {
                emptyQueryView
            } else if isSearching && seriesResults.isEmpty && itemResults.isEmpty {
                VStack(spacing: 20) {
                    ProgressView()
                        .tint(LuneColor.inkSecondary)
                    Text("Searching for \"\(trimmedQuery)\"…")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else if let errorMessage {
                VStack(spacing: 20) {
                    LuneHorizonMark(size: 56)
                    Text("Search failed")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                    LuneSecondaryGlassButton("Try again", systemImage: "arrow.clockwise") {
                        attempt += 1
                    }
                    .padding(.top, 8)
                }
            } else if hasSearched && seriesResults.isEmpty && itemResults.isEmpty {
                VStack(spacing: 20) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(LuneColor.inkMuted)
                    Text("No results for \"\(trimmedQuery)\"")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text("Try another title, original title, or browse by genre.")
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 52) {
                        if !seriesResults.isEmpty {
                            MediaShelfView(
                                title: "Series",
                                subtitle: "\(seriesResults.count)",
                                itemSpacing: 36
                            ) {
                                ForEach(seriesResults) { series in
                                    LunePosterCard(
                                        title: series.title,
                                        subtitle: LuneShellFormat.cardSubtitle(for: series),
                                        artworkPath: series.posterURL,
                                        badges: LuneShellFormat.posterBadges(for: series, enabled: enabledBadges, sources: session.activeRatingSources)
                                    ) {
                                        navigate(.series(libraryID: series.libraryID, title: series.title))
                                    }
                                }
                            }
                        }

                        if !itemResults.isEmpty {
                            MediaShelfView(
                                title: "Movies & episodes",
                                subtitle: "\(itemResults.count)",
                                itemSpacing: 36
                            ) {
                                ForEach(itemResults) { item in
                                    LunePosterCard(
                                        title: item.kind == "episode" ? (item.seriesTitle ?? item.title) : item.title,
                                        subtitle: LuneShellFormat.cardSubtitle(for: item),
                                        artworkPath: item.posterURL,
                                        badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources)
                                    ) {
                                        navigate(.item(id: item.id))
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 24)
                    .padding(.bottom, 80)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        // The room follows the focused result; before that, the first one.
        .luneAmbientSource(trimmedQuery.isEmpty ? nil : (seriesResults.first?.posterURL ?? itemResults.first?.posterURL), followsFocus: true)
        .searchable(text: $query, prompt: "Search")
        .task {
            await loadSuggestedGenres()
        }
        .task(id: SearchKey(term: trimmedQuery, attempt: attempt)) {
            await performDebouncedSearch(for: trimmedQuery)
        }
    }

    private var emptyQueryView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 36) {
                Text("Browse by genre")
                    .font(LuneFont.sectionTitle)
                    .tracking(LuneFont.Tracking.sectionTitle)
                    .foregroundStyle(LuneColor.ink)

                if suggestedGenres.isEmpty {
                    Text("Type or dictate a title above to search across all your libraries.")
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                } else {
                    GlassEffectContainer(spacing: 24) {
                        LazyVGrid(columns: genreColumns, spacing: 24) {
                            ForEach(suggestedGenres, id: \.self) { genre in
                                SearchGenreTile(title: genre) {
                                    navigate(.discover(kind: .genre, value: genre))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 80)
            .padding(.top, 36)
            .padding(.bottom, 80)
        }
        .scrollClipDisabled()
    }

    private func loadSuggestedGenres() async {
        guard suggestedGenres.isEmpty else { return }
        let client = session.client
        guard let libraries = try? await client.libraries() else { return }

        let allGenres = await withTaskGroup(of: [String].self) { group in
            for lib in libraries {
                group.addTask {
                    (try? await client.libraryFacets(libraryID: lib.id).genres) ?? []
                }
            }
            var merged = Set<String>()
            for await genres in group {
                merged.formUnion(genres)
            }
            return Array(merged).sorted()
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

        // Debounce keystrokes slightly so FTS5 queries stay snappy.
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }

        do {
            let result = try await session.client.search(query: term, limit: 40)
            guard !Task.isCancelled else { return }
            seriesResults = result.series
            itemResults = result.items
            hasSearched = true
        } catch {
            if !Task.isCancelled {
                // Results for the words before would look like the answer.
                seriesResults = []
                itemResults = []
                hasSearched = false
                errorMessage = error.plainMessage
            }
        }

        isSearching = false
    }
}

/// Uniform-height typography-first Apple TV+ browse tile for genre discovery.
private struct SearchGenreTile: View {
    let title: String
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(isFocused ? LuneColor.onAccent : LuneColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76)
                .padding(.horizontal, 16)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.roundedRectangle(radius: 18))
        .focused($isFocused)
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}
