import SwiftUI
import LuneKit
import LuneUI

private enum MyListTab: String, CaseIterable {
    case watchlist
    case favorites
}

/// Personal Watchlist & Favorites view with segmented Liquid Glass toggle and 6-column 2:3 grid.
struct MyListView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate

    @State private var activeTab: MyListTab = .watchlist
    @State private var watchlistItems: [MediaItemSummaryDTO] = []
    @State private var favoriteItems: [MediaItemSummaryDTO] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let columns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    private var currentItems: [MediaItemSummaryDTO] {
        activeTab == .watchlist ? watchlistItems : favoriteItems
    }

    var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if isLoading && watchlistItems.isEmpty && favoriteItems.isEmpty {
                ProgressView()
                    .tint(LuneColor.inkSecondary)
            } else if let errorMessage, watchlistItems.isEmpty && favoriteItems.isEmpty {
                VStack(spacing: 20) {
                    LuneHorizonMark(size: 56)
                    Text("Couldn't Load My List")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                    LuneSecondaryGlassButton("Try Again", systemImage: "arrow.clockwise") {
                        Task { await loadLists() }
                    }
                }
            } else if currentItems.isEmpty {
                VStack(spacing: 20) {
                    Image(systemName: activeTab == .watchlist ? "bookmark" : "heart")
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(LuneColor.inkMuted)
                    Text(activeTab == .watchlist ? "Your Watchlist is Empty" : "No Favorites Yet")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(
                        activeTab == .watchlist
                            ? "Bookmark movies, episodes, or series to queue them here."
                            : "Mark your favorite titles with a heart to find them quickly."
                    )
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 680)
                }
                .padding(60)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 56) {
                        ForEach(currentItems) { item in
                            LunePosterCard(
                                title: item.kind == "episode" ? (item.seriesTitle ?? item.title) : item.title,
                                subtitle: LuneShellFormat.cardSubtitle(for: item),
                                artworkPath: item.posterURL,
                                badges: LuneShellFormat.posterBadges(for: item, enabled: enabledBadges, sources: session.activeRatingSources)
                            ) {
                                navigate(.item(id: item.id))
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    Task { await removeItem(item) }
                                } label: {
                                    Label(
                                        activeTab == .watchlist ? "Remove from Watchlist" : "Remove from Favorites",
                                        systemImage: activeTab == .watchlist ? "bookmark.slash" : "heart.slash"
                                    )
                                }
                            }
                        }
                    }
                    // Must fit the safe area: see `LuneSpacing.tabRootGridInset`.
                    .padding(.horizontal, LuneSpacing.tabRootGridInset)
                    .padding(.top, 28)
                    .padding(.bottom, 80)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        // The room follows the focused poster; before that, the first one.
        .luneAmbientSource(currentItems.first?.posterURL, followsFocus: true)
        .safeAreaBar(edge: .top) {
            HStack {
                GlassEffectContainer(spacing: 22) {
                    HStack(spacing: 22) {
                        LuneSecondaryGlassButton(
                            "Watchlist (\(watchlistItems.count))",
                            systemImage: "bookmark.fill",
                            isActive: activeTab == .watchlist
                        ) {
                            activeTab = .watchlist
                        }

                        LuneSecondaryGlassButton(
                            "Favorites (\(favoriteItems.count))",
                            systemImage: "heart.fill",
                            isActive: activeTab == .favorites
                        ) {
                            activeTab = .favorites
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, LuneSpacing.tabRootGridInset) // aligned with the poster grid
            .padding(.vertical, 14)
            .focusSection()
        }
        .task(id: router.libraryRefreshEpoch) {
            await loadLists()
        }
    }

    private func loadLists() async {
        isLoading = true
        errorMessage = nil

        let client = session.client
        do {
            async let watchlistTask = client.watchlist(limit: 200)
            async let favoritesTask = client.favorites(limit: 200)
            let (wl, fav) = try await (watchlistTask, favoritesTask)
            watchlistItems = wl.items
            favoriteItems = fav.items
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }

        isLoading = false
    }

    private func removeItem(_ item: MediaItemSummaryDTO) async {
        do {
            if activeTab == .watchlist {
                try await session.client.removeFromWatchlist(itemID: item.id)
                watchlistItems.removeAll { $0.id == item.id }
            } else {
                try await session.client.removeFromFavorites(itemID: item.id)
                favoriteItems.removeAll { $0.id == item.id }
            }
            router.notifyLibraryMutation()
        } catch {
            // Keep UI stable on transient failure
        }
    }
}
