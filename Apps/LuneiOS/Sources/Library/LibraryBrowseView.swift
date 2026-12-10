import SwiftUI
import LuneKit
import LuneUI

/// A library's titles in an adaptive poster grid with infinite scroll. Sort and filters live in a
/// toolbar menu (the tvOS filter bar's pills, as menus); anime libraries get an All / Series / Films
/// segmented control above the grid.
struct LibraryBrowseView: View {
    let library: LibraryDTO

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var model: LibraryBrowseModel
    @State private var filter = LibraryFilterState()

    init(library: LibraryDTO) {
        self.library = library
        _model = State(initialValue: LibraryBrowseModel(library: library, prefetchThreshold: 18))
    }

    private var layout: LuneLayout { LuneLayout(sizeClass) }
    private var isAnime: Bool { library.kind.lowercased() == "anime" }

    var body: some View {
        content
            .background(LuneColor.canvas.ignoresSafeArea())
            .navigationTitle(library.name)
            .toolbarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    LibraryFilterMenu(
                        libraryKind: library.kind,
                        facets: model.facets,
                        ratingSource: session.primaryRatingSource,
                        filter: $filter
                    )
                }
                if sizeClass == .regular {
                    AccountToolbarItem()
                }
            }
            .refreshable { await refresh() }
            .task(id: library.id) {
                await model.loadFacets(client: session.client)
            }
            .task(id: "\(library.id)|\(filter.hashValue)|\(session.primaryRatingSource.rawValue)|\(router.libraryRefreshEpoch)") {
                await refresh()
            }
    }

    private func refresh() async {
        await model.refresh(client: session.client, filter: filter, ratingSource: session.primaryRatingSource)
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.entries.isEmpty {
            LoadingStateView(message: "Loading \(library.name)…")
        } else if let error = model.errorMessage, model.entries.isEmpty {
            MessageStateView(
                title: "Couldn't Load \(library.name)",
                message: error,
                systemImage: "exclamationmark.triangle",
                actionTitle: "Try Again"
            ) {
                Task { await refresh() }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isAnime {
                        Picker("Show", selection: $filter.animeScope) {
                            ForEach(AnimeScopeFilter.allCases, id: \.self) { scope in
                                Text(scope.label).tag(scope)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, layout.horizontalInset)
                    }

                    if filter.hasActiveFilters {
                        ActiveFilterSummary(filter: $filter, ratingSource: session.primaryRatingSource)
                            .padding(.horizontal, layout.horizontalInset)
                    }

                    if model.entries.isEmpty {
                        emptyState
                    } else {
                        grid
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
    }

    private var grid: some View {
        VStack(spacing: 20) {
            LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                let prefetchIDs = model.prefetchIDs
                ForEach(model.entries) { entry in
                    card(for: entry)
                        .onAppear {
                            guard prefetchIDs.contains(entry.id) else { return }
                            Task { await model.loadMoreIfNeeded(after: entry, client: session.client, filter: filter) }
                        }
                }
            }
            .padding(.horizontal, layout.horizontalInset)

            if model.hasMoreItems(filter: filter) {
                ProgressView()
                    .opacity(model.isLoadingMore ? 1 : 0)
                    .frame(height: 44)
            }
        }
    }

    private var emptyState: some View {
        MessageStateView(
            title: filter.hasActiveFilters ? "No Matching Titles" : "\(library.name) is Empty",
            message: filter.hasActiveFilters
                ? "Try adjusting or clearing your filters."
                : "Scan this library on your Lune server to populate titles.",
            systemImage: filter.hasActiveFilters ? "line.3.horizontal.decrease.circle" : "film.stack",
            actionTitle: filter.hasActiveFilters ? "Clear Filters" : nil,
            action: filter.hasActiveFilters ? { filter.resetFilters() } : nil
        )
        .padding(.top, 60)
    }

    @ViewBuilder
    private func card(for entry: LibraryBrowseEntry) -> some View {
        switch entry {
        case let .series(series): SeriesPosterButton(series: series)
        case let .item(item): ItemPosterButton(item: item, title: item.title)
        }
    }
}

// MARK: - Filter Menu

/// Sort + filters as one toolbar menu. The icon fills when any filter is active.
struct LibraryFilterMenu: View {
    let libraryKind: String
    let facets: LibraryFacets
    let ratingSource: RatingSource
    @Binding var filter: LibraryFilterState

    private var decades: [Int] {
        Array(Set(facets.years.map { ($0 / 10) * 10 })).sorted(by: >)
    }

    private var showDecades: Bool {
        facets.years.count > 6 && decades.count > 1
    }

    var body: some View {
        Menu {
            Picker("Sort By", selection: $filter.sort) {
                ForEach(LibrarySortOption.allCases, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.menu)

            Section {
                Toggle("Favorites Only", systemImage: "heart", isOn: $filter.onlyFavorites)

                Picker(selection: $filter.watched) {
                    ForEach(LibraryWatchedFilter.allCases, id: \.self) { option in
                        Text(option == .all ? "All" : option.label).tag(option)
                    }
                } label: {
                    Label("Watched Status", systemImage: "eye")
                }
                .pickerStyle(.menu)

                if !facets.genres.isEmpty {
                    Picker(selection: $filter.genre) {
                        Text("All Genres").tag(String?.none)
                        ForEach(facets.genres, id: \.self) { genre in
                            Text(genre).tag(Optional(genre))
                        }
                    } label: {
                        Label("Genre", systemImage: "tag")
                    }
                    .pickerStyle(.menu)
                }

                if !facets.contentRatings.isEmpty {
                    Picker(selection: $filter.contentRating) {
                        Text("All Ratings").tag(String?.none)
                        ForEach(facets.contentRatings, id: \.self) { rating in
                            Text(rating).tag(Optional(rating))
                        }
                    } label: {
                        Label("Content Rating", systemImage: "shield")
                    }
                    .pickerStyle(.menu)
                }

                if !facets.years.isEmpty {
                    Menu {
                        Button("All Years") {
                            filter.year = nil
                            filter.decade = nil
                        }
                        if showDecades {
                            Section("Decades") {
                                ForEach(decades, id: \.self) { decade in
                                    checkButton("\(decade)s", isOn: filter.decade == decade && filter.year == nil) {
                                        filter.decade = decade
                                        filter.year = nil
                                    }
                                }
                            }
                        }
                        Section("Years") {
                            ForEach(facets.years, id: \.self) { year in
                                checkButton(String(year), isOn: filter.year == year) {
                                    filter.year = year
                                    filter.decade = nil
                                }
                            }
                        }
                    } label: {
                        Label("Year", systemImage: "calendar")
                        Text(yearLabel)
                    }
                }

                Picker(selection: $filter.minRating) {
                    Text("Any Score").tag(Int?.none)
                    ForEach([7, 8, 9], id: \.self) { minimum in
                        Text(ratingSource.minimumScoreLabel(minimum)).tag(Optional(minimum))
                    }
                } label: {
                    Label("Minimum Score", systemImage: "star")
                }
                .pickerStyle(.menu)
            }

            if filter.hasActiveFilters {
                Section {
                    Button("Clear Filters", systemImage: "xmark.circle", role: .destructive) {
                        filter.resetFilters()
                    }
                }
            }
        } label: {
            Label(
                "Sort & Filter",
                systemImage: filter.hasActiveFilters
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
        }
        .menuActionDismissBehavior(.disabled)
    }

    private var yearLabel: String {
        if let year = filter.year { return String(year) }
        if let decade = filter.decade { return "\(decade)s" }
        return "All"
    }

    @ViewBuilder
    private func checkButton(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isOn {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

/// Removable chips for the active filters, so the grid explains why it's short.
private struct ActiveFilterSummary: View {
    @Binding var filter: LibraryFilterState
    let ratingSource: RatingSource

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if filter.onlyFavorites {
                    chip("Favorites") { filter.onlyFavorites = false }
                }
                if filter.watched != .all {
                    chip(filter.watched.label) { filter.watched = .all }
                }
                if let genre = filter.genre {
                    chip(genre) { filter.genre = nil }
                }
                if let rating = filter.contentRating {
                    chip(rating) { filter.contentRating = nil }
                }
                if let year = filter.year {
                    chip(String(year)) { filter.year = nil }
                } else if let decade = filter.decade {
                    chip("\(decade)s") { filter.decade = nil }
                }
                if let minimum = filter.minRating {
                    chip(ratingSource.minimumScoreLabel(minimum)) { filter.minRating = nil }
                }
            }
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
            }
            .font(LuneFont.pill)
        }
        .buttonStyle(.glass)
        .accessibilityLabel("Remove \(title) filter")
    }
}
