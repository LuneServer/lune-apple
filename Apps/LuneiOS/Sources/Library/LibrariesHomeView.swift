import SwiftUI
import LuneKit
import LuneUI

/// iPhone Library tab: My List, then Libraries (every library plus Collections when enabled),
/// matching the tvOS / iPad sidebar hierarchy.
struct LibrariesHomeView: View {
    let libraries: [LibraryDTO]

    @Environment(AuthSession.self) private var session
    @Environment(\.luneNavigate) private var navigate

    var body: some View {
        List {
            Section {
                row("My List", systemImage: "bookmark") { navigate(.myList) }
            }

            if !libraries.isEmpty || session.collectionsEnabled {
                Section("Libraries") {
                    ForEach(libraries) { library in
                        row(library.name, systemImage: LuneShellFormat.libraryIcon(for: library.kind)) {
                            navigate(.library(library))
                        }
                    }
                    if session.collectionsEnabled {
                        row("Collections", systemImage: LuneShellFormat.collectionsIcon) { navigate(.collections) }
                    }
                }
            }
        }
        .navigationTitle("Library")
        .toolbar { AccountToolbarItem() }
    }

    private func row(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage)
                    .foregroundStyle(LuneColor.ink)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - My List

private enum MyListTab: String, CaseIterable {
    case watchlist
    case favorites

    var label: String { self == .watchlist ? "Watchlist" : "Favorites" }
}

/// Watchlist and Favorites behind a segmented control. Long-press a poster to remove it.
struct MyListView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var activeTab: MyListTab = .watchlist
    @State private var watchlistItems: [MediaItemSummaryDTO] = []
    @State private var favoriteItems: [MediaItemSummaryDTO] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    private var currentItems: [MediaItemSummaryDTO] {
        activeTab == .watchlist ? watchlistItems : favoriteItems
    }

    var body: some View {
        Group {
            if isLoading && watchlistItems.isEmpty && favoriteItems.isEmpty {
                LoadingStateView()
            } else if let errorMessage, watchlistItems.isEmpty && favoriteItems.isEmpty {
                MessageStateView(
                    title: "Couldn't Load My List",
                    message: errorMessage,
                    systemImage: "exclamationmark.triangle",
                    actionTitle: "Try Again"
                ) {
                    Task { await loadLists() }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("List", selection: $activeTab) {
                            ForEach(MyListTab.allCases, id: \.self) { tab in
                                Text(tab.label).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, layout.horizontalInset)

                        if currentItems.isEmpty {
                            MessageStateView(
                                title: activeTab == .watchlist ? "Your Watchlist is Empty" : "No Favorites Yet",
                                message: activeTab == .watchlist
                                    ? "Add films and shows to your watchlist from their detail page."
                                    : "Favorite titles from their detail page to keep them here.",
                                systemImage: activeTab == .watchlist ? "bookmark" : "heart"
                            )
                            .padding(.top, 60)
                        } else {
                            LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                                ForEach(currentItems) { item in
                                    ItemPosterButton(item: item)
                                        .contextMenu {
                                            Button(
                                                activeTab == .watchlist ? "Remove from Watchlist" : "Remove from Favorites",
                                                systemImage: activeTab == .watchlist ? "bookmark.slash" : "heart.slash",
                                                role: .destructive
                                            ) {
                                                Task { await removeItem(item) }
                                            }
                                        }
                                }
                            }
                            .padding(.horizontal, layout.horizontalInset)
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .refreshable { await loadLists() }
            }
        }
        .background { LuneAmbientBackground().ignoresSafeArea() }
        // The room takes the first poster on the list.
        .luneAmbientSource(currentItems.first?.posterURL)
        .navigationTitle("My List")
        .toolbar {
            if sizeClass == .regular {
                AccountToolbarItem()
            }
        }
        .task(id: router.libraryRefreshEpoch) {
            await loadLists()
        }
    }

    private func loadLists() async {
        if watchlistItems.isEmpty && favoriteItems.isEmpty { isLoading = true }
        errorMessage = nil
        let client = session.client
        do {
            async let watchlistTask = client.watchlist(limit: 200)
            async let favoritesTask = client.favorites(limit: 200)
            let (watchlist, favorites) = try await (watchlistTask, favoritesTask)
            watchlistItems = watchlist.items
            favoriteItems = favorites.items
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
        isLoading = false
    }

    private func removeItem(_ item: MediaItemSummaryDTO) async {
        let tab = activeTab
        do {
            if tab == .watchlist {
                try await session.client.removeFromWatchlist(itemID: item.id)
                watchlistItems.removeAll { $0.id == item.id }
            } else {
                try await session.client.removeFromFavorites(itemID: item.id)
                favoriteItems.removeAll { $0.id == item.id }
            }
            router.notifyLibraryMutation()
        } catch {
            // Keep the grid as-is on a transient failure.
        }
    }
}
