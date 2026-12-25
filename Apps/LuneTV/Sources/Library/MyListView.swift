import SwiftUI
import LuneKit
import LuneUI

/// Personal Watchlist & Favorites view with segmented Liquid Glass toggle and 6-column 2:3 grid.
struct MyListView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate

    @State private var activeTab: MarkedTitlesModel.List = .watchlist
    @State private var watchlist = MarkedTitlesModel(.watchlist)
    @State private var favorites = MarkedTitlesModel(.favorites)

    private let columns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private var enabledBadges: [PosterBadge]? {
        session.currentUser?.preferences.posterBadges
    }

    /// The list on screen.
    private var current: MarkedTitlesModel {
        activeTab == .watchlist ? watchlist : favorites
    }

    var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if current.isLoading && current.items.isEmpty {
                ProgressView()
                    .tint(LuneColor.inkSecondary)
            } else if let errorMessage = current.errorMessage, current.items.isEmpty {
                VStack(spacing: 20) {
                    LuneHorizonMark(size: 56)
                    Text("Couldn't load My List")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                    LuneSecondaryGlassButton("Try again", systemImage: "arrow.clockwise") {
                        Task { await loadLists() }
                    }
                }
            } else if current.items.isEmpty {
                VStack(spacing: 20) {
                    Image(systemName: activeTab == .watchlist ? "bookmark" : "heart")
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(LuneColor.inkMuted)
                    Text(activeTab == .watchlist ? "Your watchlist is empty" : "No favorites yet")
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
                        ForEach(current.items) { item in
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
                                    Task { await current.remove(item, client: session.client, router: router) }
                                } label: {
                                    Label(
                                        activeTab == .watchlist ? "Remove from Watchlist" : "Remove from Favorites",
                                        systemImage: activeTab == .watchlist ? "bookmark.slash" : "heart.slash"
                                    )
                                }
                            }
                            .onAppear {
                                guard current.hasMore else { return }
                                Task { await current.loadMoreIfNeeded(after: item, client: session.client) }
                            }
                        }
                    }
                    // Must fit the safe area: see `LuneSpacing.tabRootGridInset`.
                    .padding(.horizontal, LuneSpacing.tabRootGridInset)
                    .padding(.top, 28)

                    if current.hasMore {
                        LoadMoreFooter(isLoading: current.isLoadingMore, failed: current.loadMoreFailed) {}
                    }
                    Color.clear.frame(height: 80)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        // The room follows the focused poster; before that, the first one.
        .luneAmbientSource(current.items.first?.posterURL, followsFocus: true)
        .safeAreaBar(edge: .top) {
            HStack {
                GlassEffectContainer(spacing: 22) {
                    HStack(spacing: 22) {
                        LuneSecondaryGlassButton(
                            "Watchlist (\(watchlist.total))",
                            systemImage: "bookmark.fill",
                            isActive: activeTab == .watchlist
                        ) {
                            activeTab = .watchlist
                        }

                        LuneSecondaryGlassButton(
                            "Favorites (\(favorites.total))",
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
        async let first: Void = watchlist.load(client: session.client)
        async let second: Void = favorites.load(client: session.client)
        _ = await (first, second)
        if let why = current.errorMessage, !current.items.isEmpty {
            router.showNotice("Couldn\u{2019}t refresh My List. \(why)")
        }
    }
}
