import SwiftUI
import LuneKit
import LuneUI

/// A library as a preview band above a 6-column 2:3 poster wall, with a slim filter row (Shuffle,
/// Filters, genre chips) and automatic (infinite-scroll) pagination. Loading and paging live in the
/// shared `LibraryBrowseModel`; the band's debounced title, lazy synopsis and Play/Pause playback
/// in the shared `LibraryPreviewModel` (both also used by iOS).
///
/// The band (with the filter row pinned at its foot) sits above the wall, which slides under only
/// its faded foot; every focused row rests just below it. Play/Pause on the Siri Remote plays the
/// focused poster.
struct LibraryBrowseView: View {
    let library: LibraryDTO

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate

    @State private var filterState = LibraryFilterState()
    /// Two rows of the 6-column grid ahead of the end start the next page.
    @State private var model: LibraryBrowseModel
    @State private var preview = LibraryPreviewModel()
    /// The poster holding focus (`LibraryBrowseEntry.id`); `nil` when focus is off the wall.
    @FocusState private var focusedEntryID: String?
    @FocusState private var focusedLetter: String?

    init(library: LibraryDTO) {
        self.library = library
        self._model = State(initialValue: LibraryBrowseModel(library: library, prefetchThreshold: 12))
    }

    private let columns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    private func refresh(force: Bool = false) async {
        await model.refresh(
            client: session.client,
            filter: filterState,
            ratingSource: session.primaryRatingSource,
            epoch: router.libraryRefreshEpoch,
            force: force
        )
        if let why = model.errorMessage, !model.entries.isEmpty {
            router.showNotice("Couldn\u{2019}t refresh \(library.name). \(why)")
        }
    }

    private func entry(withID id: String?) -> LibraryBrowseEntry? {
        guard let id else { return nil }
        return model.entries.first { $0.id == id }
    }

    /// Play/Pause on the focused poster: resume a film, or play a series' next-up episode.
    private func playFocusedEntry() {
        guard let entry = entry(withID: focusedEntryID) else { return }
        Task {
            await preview.play(entry, client: session.client, router: router, navigate: navigate)
        }
    }

    /// Opens a random title from the loaded wall (other than the one in the band).
    private func shuffle() {
        let pool = model.entries.count > 1
            ? model.entries.filter { $0.id != preview.settled?.id }
            : model.entries
        guard let pick = pool.randomElement() else { return }
        navigate(pick.detailDestination)
    }

    /// Brings the first title of `letter` to the top of the wall and focuses it.
    private func jump(to letter: String, scroll: ScrollViewProxy) {
        guard model.loadingLetter == nil else { return }
        Task {
            guard let id = await model.firstEntry(of: letter, client: session.client) else {
                if model.loadMoreFailed { router.showNotice("Couldn\u{2019}t load titles under \(TitleLetters.glyph(letter)). Try again.") }
                return
            }
            // Moved on while it loaded: leave focus where it went.
            guard focusedLetter == letter else { return }
            // The wall is lazy: it has to take in the new titles before it can scroll to one, and
            // the poster has to be there before it can take focus.
            for _ in 0..<12 where focusedLetter == letter {
                try? await Task.sleep(for: .milliseconds(50))
                scroll.scrollTo(id, anchor: .top)
                try? await Task.sleep(for: .milliseconds(50))
                guard focusedLetter == letter else { return }
                focusedEntryID = id
            }
        }
    }

    private var filterBar: some View {
        LibraryFilterBar(
            libraryKind: library.kind,
            facets: model.facets,
            ratingSource: session.primaryRatingSource,
            state: $filterState,
            endsBeforeLetters: model.letters != nil,
            canShuffle: !model.entries.isEmpty,
            onShuffle: shuffle
        )
    }

    private var previewBand: some View {
        LibraryPreviewBand(
            // Until a poster has held focus, the band previews the wall's first title (as the web's
            // preview card does) rather than repeating the library name the tab title already shows.
            content: (preview.settled ?? model.entries.first).map {
                LibraryPreviewContent(entry: $0, ratingSources: session.activeRatingSources)
            },
            overview: (preview.settled ?? model.entries.first).flatMap { preview.overview(for: $0) },
            restingTitle: library.name,
            restingMeta: [
                model.hasMoreItems ? nil : (model.entries.count == 1 ? "1 title" : "\(model.entries.count) titles"),
                filterState.genre,
            ],
            isStartingPlayback: preview.isStartingPlayback
        ) {
            filterBar
        }
    }

    var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if model.isLoading && model.entries.isEmpty {
                VStack(spacing: 20) {
                    ProgressView()
                        .tint(LuneColor.inkSecondary)
                    Text("Loading \(library.name)…")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else if let errorMessage = model.errorMessage, model.entries.isEmpty {
                // With the filters, so whatever was just chosen can be changed back.
                VStack(spacing: 0) {
                    filterBar
                        .padding(.top, 12)

                    Spacer(minLength: 0)

                    VStack(spacing: 20) {
                        LuneHorizonMark(size: 56)
                        Text("Couldn't load \(library.name)")
                            .font(LuneFont.sectionTitle)
                            .foregroundStyle(LuneColor.ink)
                        Text(errorMessage)
                            .font(LuneFont.body)
                            .foregroundStyle(LuneColor.inkSecondary)
                        LuneSecondaryGlassButton("Try again", systemImage: "arrow.clockwise") {
                            Task { await refresh(force: true) }
                        }
                    }
                    .padding(60)

                    Spacer(minLength: 0)
                }
            } else if model.entries.isEmpty {
                VStack(spacing: 0) {
                    filterBar
                        .padding(.top, 12)

                    Spacer(minLength: 0)

                    VStack(spacing: 20) {
                        LuneHorizonMark(size: 56)
                        Text(filterState.hasActiveFilters ? "No matching titles" : "\(library.name) is empty")
                            .font(LuneFont.sectionTitle)
                            .foregroundStyle(LuneColor.ink)
                        Text(
                            filterState.hasActiveFilters
                                ? "Try adjusting or clearing your active filters."
                                : "Scan this library on your Lune server to populate titles."
                        )
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        if filterState.hasActiveFilters {
                            LuneSecondaryGlassButton("Clear filters", systemImage: "xmark") {
                                filterState.resetFilters()
                            }
                            .padding(.top, 8)
                        }
                    }
                    .padding(60)

                    Spacer(minLength: 0)
                }
            } else {
                // The wall's own frame starts at the band's foot rather than running under a
                // `safeAreaBar`: the focus engine measures against that frame and ignores the bar's
                // inset, so scrolling up it would park the focused poster behind the band.
                ScrollViewReader { scroll in
                    VStack(spacing: -LibraryPreviewBandMetrics.footFade) {
                        previewBand
                            .zIndex(1)

                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 24) {
                                LazyVGrid(columns: columns, spacing: 56) {
                                    let prefetchIDs = model.prefetchIDs
                                    ForEach(model.entries) { entry in
                                        card(for: entry)
                                            .focused($focusedEntryID, equals: entry.id)
                                            .onAppear {
                                                if prefetchIDs.contains(entry.id) {
                                                    Task {
                                                        await model.loadMoreIfNeeded(
                                                            after: entry,
                                                            client: session.client
                                                        )
                                                    }
                                                }
                                            }
                                    }
                                }
                                .scrollTargetLayout()
                                // Must fit the safe area: see `LuneSpacing.tabRootGridInset`.
                                .padding(.horizontal, LuneSpacing.tabRootGridInset)

                                // Non-focusable footer: never put a focusable control here that
                                // disables or removes itself while loading, or the Siri Remote
                                // loses focus and the grid appears frozen.
                                if model.hasMoreItems {
                                    LoadMoreFooter(isLoading: model.isLoadingMore, failed: model.loadMoreFailed) {}
                                }
                            }
                            .replacingTitles(model.isReplacing)
                            .padding(.bottom, 80)
                        }
                        // Clear of the band's fade, with room for a focused poster's lift; every focused
                        // row then comes to rest there, whichever way the wall is moving.
                        .contentMargins(.top, LibraryPreviewBandMetrics.footFade + 40, for: .scrollContent)
                        .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
                        .scrollEdgeEffectStyle(.soft, for: .top)
                        // Delivered while a descendant (the focused poster) holds focus.
                        .onPlayPauseCommand(perform: playFocusedEntry)
                    }
                    // On the stack, so it governs the filter row too: coming in from the sidebar lands on
                    // the first title, not the filters (the focus engine's default, as the top-most
                    // control).
                    .defaultFocus($focusedEntryID, model.entries.first?.id, priority: .userInitiated)
                    // In the margin beyond the wall, clear of a focused poster's lift.
                    .overlay(alignment: .trailing) {
                        if let letters = model.letters {
                            LetterStrip(
                                letters: letters.present,
                                loading: model.loadingLetter,
                                focusedLetter: $focusedLetter,
                                onSelect: { jump(to: $0, scroll: scroll) }
                            )
                            .offset(x: 28)
                        }
                    }
                }
            }
        }
        // The room takes the settled preview's picture, not every poster focus passes over; before
        // anything settles, the first poster. It changes the moment the band's copy does (the
        // band's debounce stands in for the room's rest), rendered ahead from when focus lands.
        .luneAmbientSource(
            preview.settled?.posterURL ?? model.entries.first?.posterURL,
            upcoming: entry(withID: focusedEntryID)?.posterURL,
            immediate: true
        )
        .onChange(of: focusedEntryID) { _, id in
            preview.focus(entry(withID: id), client: session.client)
        }
        .onChange(of: model.entries) { _, entries in
            preview.retain(in: entries)
        }
        .task(id: library.id) {
            await model.loadFacets(client: session.client)
        }
        // A refresh with the same library + filter (the `libraryRefreshEpoch` bump after playback)
        // is soft: the model refetches the loaded depth so the focused card survives.
        .task(id: "\(library.id)|\(filterState.hashValue)|\(session.primaryRatingSource.rawValue)|\(router.libraryRefreshEpoch)") {
            await refresh()
        }
    }

    @ViewBuilder
    private func card(for entry: LibraryBrowseEntry) -> some View {
        switch entry {
        case let .series(series):
            LunePosterCard(
                title: series.title,
                subtitle: LuneShellFormat.cardSubtitle(for: series),
                artworkPath: series.posterURL,
                badges: LuneShellFormat.posterBadges(for: series, enabled: enabledBadges, sources: session.activeRatingSources)
            ) {
                navigate(.series(libraryID: series.libraryID, title: series.title))
            }

        case let .item(item):
            LunePosterCard(
                title: item.title,
                subtitle: LuneShellFormat.cardSubtitle(for: item),
                artworkPath: item.posterURL,
                badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources)
            ) {
                navigate(.item(id: item.id))
            }
        }
    }
}
