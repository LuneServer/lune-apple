import SwiftUI
import LuneKit
import LuneUI

/// 6-column 2:3 poster grid for browsing Movies, TV Shows, Anime, or other libraries
/// with facet-driven Liquid Glass filtering and automatic (infinite-scroll) pagination. Loading and
/// paging live in the shared `LibraryBrowseModel` (also used by iOS).
struct LibraryBrowseView: View {
    let library: LibraryDTO

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate

    @State private var filterState = LibraryFilterState()
    /// Two rows of the 6-column grid ahead of the end start the next page.
    @State private var model: LibraryBrowseModel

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

    private var hasMoreItems: Bool {
        model.hasMoreItems(filter: filterState)
    }

    private func refresh() async {
        await model.refresh(client: session.client, filter: filterState, ratingSource: session.primaryRatingSource)
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if model.isLoading && model.entries.isEmpty {
                VStack(spacing: 20) {
                    ProgressView()
                        .tint(LuneColor.inkSecondary)
                    Text("Loading \(library.name)…")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            } else if let errorMessage = model.errorMessage, model.entries.isEmpty {
                VStack(spacing: 20) {
                    LuneHorizonMark(size: 56)
                    Text("Couldn't Load \(library.name)")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                    LuneSecondaryGlassButton("Try Again", systemImage: "arrow.clockwise") {
                        Task { await refresh() }
                    }
                }
                .padding(60)
            } else if model.entries.isEmpty {
                VStack(spacing: 0) {
                    LibraryFilterBar(
                        libraryKind: library.kind,
                        facets: model.facets,
                        ratingSource: session.primaryRatingSource,
                        state: $filterState
                    )
                    .padding(.top, 12)

                    Spacer(minLength: 0)

                    VStack(spacing: 20) {
                        LuneHorizonMark(size: 56)
                        Text(filterState.hasActiveFilters ? "No Matching Titles" : "\(library.name) is Empty")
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
                            LuneSecondaryGlassButton("Clear Filters", systemImage: "xmark") {
                                filterState.resetFilters()
                            }
                            .padding(.top, 8)
                        }
                    }
                    .padding(60)

                    Spacer(minLength: 0)
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        LibraryFilterBar(
                            libraryKind: library.kind,
                            facets: model.facets,
                            ratingSource: session.primaryRatingSource,
                            state: $filterState
                        )
                        .padding(.top, 12)

                        LazyVGrid(columns: columns, spacing: 56) {
                            let prefetchIDs = model.prefetchIDs
                            ForEach(model.entries) { entry in
                                card(for: entry)
                                    .onAppear {
                                        if prefetchIDs.contains(entry.id) {
                                            Task {
                                                await model.loadMoreIfNeeded(
                                                    after: entry,
                                                    client: session.client,
                                                    filter: filterState
                                                )
                                            }
                                        }
                                    }
                            }
                        }
                        // Must fit the safe area: see `LuneSpacing.tabRootGridInset`.
                        .padding(.horizontal, LuneSpacing.tabRootGridInset)
                        .padding(.top, 8)

                        // Non-focusable footer: never put a focusable control here that
                        // disables or removes itself while loading, or the Siri Remote
                        // loses focus and the grid appears frozen.
                        if hasMoreItems {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .tint(LuneColor.inkSecondary)
                                    .opacity(model.isLoadingMore ? 1 : 0)
                                Spacer()
                            }
                            .frame(height: 60)
                            .padding(.top, 12)
                        }
                    }
                    .padding(.bottom, 80)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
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
