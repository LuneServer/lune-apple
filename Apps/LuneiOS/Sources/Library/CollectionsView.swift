import SwiftUI
import LuneKit
import LuneUI

/// Every collection in a paged poster grid (same paging rules as the tvOS view: a generation
/// guard, a soft refresh that keeps the loaded depth, and stable pages on transient errors).
struct CollectionsView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var collections: [CollectionDTO] = []
    @State private var totalCount = 0
    @State private var nextOffset = 0
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var loadGeneration = 0

    private let pageSize = 60
    private let prefetchThreshold = 12
    private var layout: LuneLayout { LuneLayout(sizeClass) }
    private var hasMore: Bool { nextOffset < totalCount }

    var body: some View {
        Group {
            if isLoading && collections.isEmpty {
                LoadingStateView(message: "Loading collections…")
            } else if let errorMessage, collections.isEmpty {
                MessageStateView(
                    title: "Couldn't load collections",
                    message: errorMessage,
                    systemImage: "exclamationmark.triangle",
                    actionTitle: "Try again"
                ) {
                    Task { await reload() }
                }
            } else if collections.isEmpty {
                MessageStateView(
                    title: "No collections yet",
                    message: "Collections appear once your server groups related films together.",
                    systemImage: LuneShellFormat.collectionsIcon
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                        let prefetchIDs = Set(collections.suffix(prefetchThreshold).map(\.id))
                        ForEach(collections) { collection in
                            Button {
                                navigate(.collection(id: collection.id))
                            } label: {
                                FlexiblePosterCard(
                                    title: collection.name,
                                    subtitle: collection.itemCount == 1 ? "1 title" : "\(collection.itemCount) titles",
                                    artworkPath: collection.posterURL
                                )
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if prefetchIDs.contains(collection.id) {
                                    Task { await loadMore() }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, layout.horizontalInset)
                    .padding(.vertical, 8)

                    if hasMore {
                        ProgressView()
                            .opacity(isLoadingMore ? 1 : 0)
                            .frame(height: 44)
                    }
                }
                .refreshable { await reload() }
            }
        }
        .background { LuneAmbientBackground().ignoresSafeArea() }
        // The room takes the first collection's picture.
        .luneAmbientSource(collections.first.flatMap { $0.posterURL ?? $0.backdropURL })
        .navigationTitle("Collections")
        .toolbar {
            if sizeClass == .regular {
                AccountToolbarItem()
            }
        }
        .task(id: router.libraryRefreshEpoch) {
            await reload()
        }
    }

    private func reload() async {
        loadGeneration &+= 1
        let generation = loadGeneration
        let targetLimit = min(200, max(pageSize, collections.count))
        if collections.isEmpty { isLoading = true }
        errorMessage = nil
        do {
            let response = try await session.client.listCollections(limit: targetLimit, offset: 0)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            collections = response.collections
            totalCount = response.total
            nextOffset = response.collections.count
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            errorMessage = error.plainMessage
        }
        if generation == loadGeneration { isLoading = false }
    }

    private func loadMore() async {
        guard !isLoadingMore, !isLoading, hasMore else { return }
        let generation = loadGeneration
        isLoadingMore = true
        defer { if generation == loadGeneration { isLoadingMore = false } }
        do {
            let response = try await session.client.listCollections(limit: pageSize, offset: nextOffset)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            let existingIDs = Set(collections.map(\.id))
            collections.append(contentsOf: response.collections.filter { !existingIDs.contains($0.id) })
            totalCount = response.total
            nextOffset += response.collections.count
        } catch {
            // Keep the grid stable on a transient paging error.
        }
    }
}

/// One collection: a cinema-dark backdrop band with the overview, then its titles.
struct CollectionDetailView: View {
    let collectionID: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var detail: CollectionDetailDTO?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    var body: some View {
        Group {
            if let detail {
                content(detail)
            } else if isLoading {
                LoadingStateView(message: "Loading collection…")
            } else {
                MessageStateView(
                    title: "Couldn't load collection",
                    message: errorMessage ?? "Something went wrong.",
                    systemImage: "exclamationmark.triangle",
                    actionTitle: "Try again"
                ) {
                    Task { await load() }
                }
            }
        }
        .background(LuneColor.canvas.ignoresSafeArea())
        .navigationTitle(detail?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(collectionID)::\(router.libraryRefreshEpoch)") {
            await load()
        }
    }

    private func content(_ detail: CollectionDetailDTO) -> some View {
        let backdropPath = detail.backdropURL ?? detail.items.first?.backdropURL
        let posterPath = detail.posterURL ?? detail.items.first?.posterURL
        let usesPoster = LuneHeroPicture.usesPoster(backdropPath: backdropPath, posterPath: posterPath)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            LuneHeroPicture(
                                backdropPath: backdropPath,
                                posterPath: posterPath,
                                placement: .init(insets: EdgeInsets(
                                    top: 60, leading: 0, bottom: 16, trailing: layout.horizontalInset
                                )),
                                fallbackMonogram: detail.name
                            )
                        }
                        .clipped()
                    LinearGradient(
                        colors: [.clear, LuneColor.scrimInk.opacity(0.85)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        Text(detail.name)
                            .font(LuneFont.heroTitle)
                            .tracking(LuneFont.Tracking.heroTitle)
                            .foregroundStyle(.white)
                        Text(detail.itemCount == 1 ? "1 title" : "\(detail.itemCount) titles")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .padding(layout.horizontalInset)
                    // Leaves the poster its side of the band.
                    .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                        usesPoster ? width * 0.66 : width
                    }
                }
                .luneCinemaBand()

                if let overview = detail.overview, !overview.isEmpty {
                    ExpandableSynopsis(text: overview, lineLimit: 4)
                        .padding(.horizontal, layout.horizontalInset)
                }

                LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: layout.gridSpacing + 8) {
                    ForEach(detail.items) { item in
                        ItemPosterButton(item: item, title: item.title)
                    }
                }
                .padding(.horizontal, layout.horizontalInset)
            }
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
    }

    private func load() async {
        if detail == nil { isLoading = true }
        errorMessage = nil
        do {
            detail = try await session.client.getCollection(id: collectionID)
        } catch {
            if !Task.isCancelled { errorMessage = error.plainMessage }
        }
        isLoading = false
    }
}
