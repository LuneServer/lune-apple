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

/// Watchlist and Favorites behind a segmented control. Long-press a poster to remove it.
struct MyListView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var activeTab: MarkedTitlesModel.List = .watchlist
    @State private var watchlist = MarkedTitlesModel(.watchlist)
    @State private var favorites = MarkedTitlesModel(.favorites)

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    /// The list on screen.
    private var current: MarkedTitlesModel {
        activeTab == .watchlist ? watchlist : favorites
    }

    var body: some View {
        Group {
            if watchlist.isLoading && watchlist.items.isEmpty && favorites.items.isEmpty {
                LoadingStateView()
            } else if let errorMessage = current.errorMessage, watchlist.items.isEmpty && favorites.items.isEmpty {
                MessageStateView(
                    title: "Couldn't load My List",
                    message: errorMessage,
                    systemImage: "exclamationmark.triangle",
                    actionTitle: "Try again"
                ) {
                    Task { await loadLists() }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("List", selection: $activeTab) {
                            ForEach(MarkedTitlesModel.List.allCases, id: \.self) { tab in
                                Text(tab.label).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, layout.horizontalInset)

                        if let errorMessage = current.errorMessage, current.items.isEmpty {
                            MessageStateView(
                                title: "Couldn't load \(activeTab.label)",
                                message: errorMessage,
                                systemImage: "exclamationmark.triangle",
                                actionTitle: "Try again"
                            ) {
                                Task { await loadLists() }
                            }
                            .padding(.top, 60)
                        } else if current.isLoading && current.items.isEmpty {
                            LoadingStateView()
                                .padding(.top, 60)
                        } else if current.items.isEmpty {
                            MessageStateView(
                                title: activeTab == .watchlist ? "Your watchlist is empty" : "No favorites yet",
                                message: activeTab == .watchlist
                                    ? "Add films and shows to your watchlist from their detail page."
                                    : "Favorite titles from their detail page to keep them here.",
                                systemImage: activeTab == .watchlist ? "bookmark" : "heart"
                            )
                            .padding(.top, 60)
                        } else {
                            LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                                ForEach(current.items) { item in
                                    ItemPosterButton(item: item)
                                        .contextMenu {
                                            Button(
                                                activeTab == .watchlist ? "Remove from Watchlist" : "Remove from Favorites",
                                                systemImage: activeTab == .watchlist ? "bookmark.slash" : "heart.slash",
                                                role: .destructive
                                            ) {
                                                Task { await current.remove(item, client: session.client, router: router) }
                                            }
                                        }
                                        .onAppear {
                                            guard current.hasMore else { return }
                                            Task { await current.loadMoreIfNeeded(after: item, client: session.client) }
                                        }
                                }
                            }
                            .padding(.horizontal, layout.horizontalInset)

                            if current.hasMore {
                                LoadMoreFooter(isLoading: current.isLoadingMore, failed: current.loadMoreFailed) {
                                    Task { await current.loadMore(client: session.client) }
                                }
                            }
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
        .luneAmbientSource(current.items.first?.posterURL)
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
        async let first: Void = watchlist.load(client: session.client)
        async let second: Void = favorites.load(client: session.client)
        _ = await (first, second)
        if let why = current.errorMessage, !current.items.isEmpty {
            router.showNotice("Couldn\u{2019}t refresh My List. \(why)")
        }
    }
}
