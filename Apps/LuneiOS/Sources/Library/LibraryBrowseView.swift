import Combine
import GameController
import SwiftUI
import LuneKit
import LuneUI

/// A library's titles in an adaptive poster wall with infinite scroll, under a genre chip row.
/// Shuffle and one Filters menu (sort and every other filter, shared with tvOS) sit in the
/// toolbar; anime libraries get an All / Series / Films segmented control above the wall.
///
/// On a wide iPad with a pointer (trackpad or mouse), a preview card stands beside the wall and
/// follows the pointer (lune-brand "Libraries (Preview Beside the Wall)"). With touch alone, and on
/// iPhone, there is only the wall, and a tap opens the title.
struct LibraryBrowseView: View {
    let library: LibraryDTO

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.luneNavigate) private var navigate

    @State private var model: LibraryBrowseModel
    @State private var filter = LibraryFilterState()
    @State private var preview = LibraryPreviewModel()
    /// The picture the iPad card is showing (it lights the room).
    @State private var shownPreviewPicture: String?
    /// A trackpad or mouse is connected, or the pointer has hovered a poster.
    @State private var hasPointer = !GCMouse.mice().isEmpty
    @State private var contentWidth: CGFloat = 0
    /// A count, as a new scroll can start before the one it replaces has ended.
    @State private var movesUnderway = 0

    /// Narrower than this (Split View, Slide Over, a small Stage Manager window) the card would
    /// squeeze the wall to a couple of columns.
    private static let previewMinimumWidth: CGFloat = 900
    private static let top = "top"

    private var showsPreviewCard: Bool {
        sizeClass == .regular && hasPointer && contentWidth >= Self.previewMinimumWidth
    }

    init(library: LibraryDTO) {
        self.library = library
        _model = State(initialValue: LibraryBrowseModel(library: library, prefetchThreshold: 18))
    }

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    /// The iPad card's picture: the previewed title's backdrop, else its poster.
    private var previewPicture: String? {
        (preview.settled ?? model.entries.first).flatMap { $0.backdropURL ?? $0.posterURL }
    }
    private var isAnime: Bool { library.kind.lowercased() == "anime" }

    var body: some View {
        content
            .background { LuneAmbientBackground().ignoresSafeArea() }
            // The room takes the previewed title's picture as the card shows it, rendered ahead
            // while the card loads it; without the iPad card, the first poster.
            .luneAmbientSource(
                showsPreviewCard ? (shownPreviewPicture ?? previewPicture) : model.entries.first?.posterURL,
                upcoming: showsPreviewCard ? previewPicture : nil,
                immediate: true
            )
            .navigationTitle(library.name)
            .toolbarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Shuffle", systemImage: "shuffle", action: shuffle)
                        .disabled(model.entries.isEmpty)
                }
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
            .refreshable { await refresh(force: true) }
            .task(id: library.id) {
                await model.loadFacets(client: session.client)
            }
            .task(id: "\(library.id)|\(filter.hashValue)|\(session.primaryRatingSource.rawValue)|\(router.libraryRefreshEpoch)") {
                await refresh()
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
            .onReceive(Self.pointerConnectionChanges) { _ in
                hasPointer = !GCMouse.mice().isEmpty
            }
            .onChange(of: model.entries) { _, entries in
                preview.retain(in: entries)
            }
    }

    private func refresh(force: Bool = false) async {
        await model.refresh(
            client: session.client,
            filter: filter,
            ratingSource: session.primaryRatingSource,
            epoch: router.libraryRefreshEpoch,
            force: force
        )
        if let why = model.errorMessage, !model.entries.isEmpty {
            router.showNotice("Couldn\u{2019}t refresh \(library.name). \(why)")
        }
    }

    private static var pointerConnectionChanges: AnyPublisher<Notification, Never> {
        NotificationCenter.default.publisher(for: .GCMouseDidConnect)
            .merge(with: NotificationCenter.default.publisher(for: .GCMouseDidDisconnect))
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// Previews a random title beside the wall when the card is up; otherwise opens it.
    private func shuffle() {
        let pool = model.entries.count > 1
            ? model.entries.filter { $0.id != preview.settled?.id }
            : model.entries
        guard let pick = pool.randomElement() else { return }
        if showsPreviewCard {
            preview.show(pick, client: session.client)
        } else {
            navigate(pick.detailDestination)
        }
    }

    private func play(_ entry: LibraryBrowseEntry) {
        Task {
            await preview.play(entry, client: session.client, router: router, navigate: navigate)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.entries.isEmpty {
            LoadingStateView(message: "Loading \(library.name)…")
        } else {
            HStack(alignment: .top, spacing: 0) {
                if showsPreviewCard, let entry = preview.settled ?? model.entries.first {
                    // Its own scroll view: the card stays put while the wall scrolls, and a long
                    // synopsis at a large text size can still be read.
                    ScrollView {
                        LibraryPreviewCard(
                            content: LibraryPreviewContent(entry: entry, ratingSources: session.activeRatingSources),
                            overview: preview.overview(for: entry),
                            isStartingPlayback: preview.isStartingPlayback,
                            onPlay: { play(entry) },
                            onDetails: { navigate(entry.detailDestination) },
                            onPictureShown: { shownPreviewPicture = $0 }
                        )
                        .padding(.leading, layout.horizontalInset)
                        .padding(.vertical, 8)
                    }
                    .scrollIndicators(.hidden)
                    .frame(width: LibraryPreviewCard.width + layout.horizontalInset)
                    // Commit the stand-in first title so its synopsis loads if the list lacks one.
                    .task(id: entry.id) {
                        if preview.settled == nil { preview.show(entry, client: session.client) }
                    }
                }
                wall
            }
        }
    }

    private var wall: some View {
        ScrollViewReader { scroll in
            titles
                .environment(\.luneArtworkSizesAfterLayout, movesUnderway > 0)
                // A shorter list would leave the page blank, still scrolled past its end.
                .onChange(of: filter) { Task { await move(to: Self.top, scroll: scroll) } }
                .overlay(alignment: .trailing) {
                    // No room for the alphabet beside a landscape iPhone's wall.
                    if let letters = model.letters, !model.entries.isEmpty, verticalSizeClass != .compact {
                        LetterStrip(width: layout.horizontalInset, letters: letters) { letter in
                            await jump(to: letter, scroll: scroll)
                        }
                        .padding(.vertical, 8)
                    }
                }
        }
    }

    private func jump(to letter: String, scroll: ScrollViewProxy) async {
        let id = await model.firstEntry(of: letter, client: session.client)
        guard !Task.isCancelled else { return }
        if let id {
            await move(to: id, scroll: scroll)
        } else if model.loadMoreFailed {
            router.showNotice("Couldn\u{2019}t load titles under \(TitleLetters.glyph(letter)). Try again.")
        }
    }

    /// Every scroll made in code goes through here: see `luneArtworkSizesAfterLayout`.
    private func move(to id: String, scroll: ScrollViewProxy) async {
        movesUnderway += 1
        defer { movesUnderway -= 1 }
        // The wall has to take in the new titles before it can scroll to one; the second time
        // corrects for rows it had only guessed the height of.
        for _ in 0..<2 {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            scroll.scrollTo(id, anchor: .top)
        }
        try? await Task.sleep(for: .milliseconds(100))
    }

    private var titles: some View {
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

                if !model.facets.genres.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            LibraryGenreChips(genres: model.facets.genres, selection: $filter.genre)
                        }
                        .padding(.horizontal, layout.horizontalInset)
                    }
                    .scrollClipDisabled()
                }

                if filter.menuFilterCount(includesAnimeScope: false) > 0 {
                    ActiveFilterSummary(filter: $filter, ratingSource: session.primaryRatingSource)
                        .padding(.horizontal, layout.horizontalInset)
                }

                if let error = model.errorMessage, model.entries.isEmpty {
                    // Under the filters, so whatever was just chosen can be changed back.
                    MessageStateView(
                        title: "Couldn't load \(library.name)",
                        message: error,
                        systemImage: "exclamationmark.triangle",
                        actionTitle: "Try again"
                    ) {
                        Task { await refresh(force: true) }
                    }
                    .padding(.top, 60)
                } else if model.entries.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 32)
            .id(Self.top)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        // The strip stands where the indicator would.
        .scrollIndicators(model.letters == nil ? .automatic : .hidden)
    }

    private var grid: some View {
        VStack(spacing: 20) {
            LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                let prefetchIDs = model.prefetchIDs
                ForEach(model.entries) { entry in
                    card(for: entry)
                        .onAppear {
                            guard prefetchIDs.contains(entry.id) else { return }
                            Task { await model.loadMoreIfNeeded(after: entry, client: session.client) }
                        }
                }
            }
            .padding(.horizontal, layout.horizontalInset)

            if model.hasMoreItems {
                LoadMoreFooter(isLoading: model.isLoadingMore, failed: model.loadMoreFailed) {
                    Task { await model.loadMore(client: session.client) }
                }
            }
        }
        .replacingTitles(model.isReplacing)
    }

    private var emptyState: some View {
        MessageStateView(
            title: filter.hasActiveFilters ? "No matching titles" : "\(library.name) is empty",
            message: filter.hasActiveFilters
                ? "Try adjusting or clearing your filters."
                : "Scan this library on your Lune server to populate titles.",
            systemImage: filter.hasActiveFilters ? "line.3.horizontal.decrease.circle" : "film.stack",
            actionTitle: filter.hasActiveFilters ? "Clear filters" : nil,
            action: filter.hasActiveFilters ? { filter.resetFilters() } : nil
        )
        .padding(.top, 60)
    }

    @ViewBuilder
    private func card(for entry: LibraryBrowseEntry) -> some View {
        Group {
            switch entry {
            case let .series(series): SeriesPosterButton(series: series)
            case let .item(item): ItemPosterButton(item: item, title: item.title)
            }
        }
        // Touch never hovers, so a touch-only iPad keeps tap-to-open and no card.
        .onHover { inside in
            guard inside, sizeClass == .regular else { return }
            hasPointer = true
            preview.focus(entry, client: session.client)
        }
    }
}

// MARK: - Filter Menu

/// Sort and filters as one toolbar menu (the items are shared with tvOS). The icon fills when a
/// filter inside it is set.
struct LibraryFilterMenu: View {
    let libraryKind: String
    let facets: LibraryFacets
    let ratingSource: RatingSource
    @Binding var filter: LibraryFilterState

    var body: some View {
        Menu {
            LibraryFilterMenuContent(
                libraryKind: libraryKind,
                facets: facets,
                ratingSource: ratingSource,
                filter: $filter,
                includesAnimeScope: false
            )
        } label: {
            Label(
                "Filters",
                systemImage: filter.menuFilterCount(includesAnimeScope: false) > 0
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
        }
        .menuActionDismissBehavior(.disabled)
    }
}

/// Removable chips for the filters set in the Filters menu, so the grid explains why it's short.
/// (The genre shows in the chip row and the anime scope in the segmented control.)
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
