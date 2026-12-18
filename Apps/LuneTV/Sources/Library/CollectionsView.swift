import SwiftUI
import LuneKit
import LuneUI

/// Top-level Collections browser (6-column 2:3 poster grid with infinite scroll).
/// Only shown when `AuthSession.collectionsEnabled` is `true` (off by default).
struct CollectionsView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate

    @State private var collections: [CollectionDTO] = []
    @State private var totalCount: Int = 0
    @State private var nextOffset: Int = 0
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var loadGeneration: Int = 0

    private let pageSize = 60
    private let prefetchThreshold = 12

    private let columns = Array(
        repeating: GridItem(.fixed(250), spacing: 40, alignment: .top),
        count: 6
    )

    private var hasMore: Bool {
        collections.count < totalCount
    }

    var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if isLoading && collections.isEmpty {
                ProgressView()
                    .tint(LuneColor.inkSecondary)
            } else if let errorMessage, collections.isEmpty {
                VStack(spacing: 20) {
                    LuneHorizonMark(size: 56)
                    Text("Couldn't load collections")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text(errorMessage)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                    LuneSecondaryGlassButton("Try again", systemImage: "arrow.clockwise") {
                        Task { await reload() }
                    }
                }
                .padding(60)
            } else if collections.isEmpty {
                VStack(spacing: 20) {
                    Image(systemName: LuneShellFormat.collectionsIcon)
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(LuneColor.inkMuted)
                    Text("No collections yet")
                        .font(LuneFont.sectionTitle)
                        .foregroundStyle(LuneColor.ink)
                    Text("Collections created in Lune will appear here.")
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 680)
                }
                .padding(60)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 36) {
                        LazyVGrid(columns: columns, spacing: 56) {
                            ForEach(Array(collections.enumerated()), id: \.element.id) { index, collection in
                                LunePosterCard(
                                    title: collection.name,
                                    subtitle: collection.itemCount == 1 ? "1 title" : "\(collection.itemCount) titles",
                                    artworkPath: collection.posterURL ?? collection.backdropURL,
                                    badges: []
                                ) {
                                    navigate(.collection(id: collection.id))
                                }
                                .onAppear {
                                    if hasMore && index >= collections.count - prefetchThreshold {
                                        Task { await loadMore() }
                                    }
                                }
                            }
                        }
                        // Must fit the 1760pt tvOS safe area: see `LuneSpacing.tabRootGridInset`.
                        .padding(.horizontal, LuneSpacing.tabRootGridInset)
                        .padding(.top, 28)

                        if isLoadingMore {
                            HStack {
                                Spacer(minLength: 0)
                                ProgressView()
                                    .tint(LuneColor.inkSecondary)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 20)
                        }
                    }
                    .padding(.bottom, 80)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        // The room follows the focused collection; before that, the first one.
        .luneAmbientSource(collections.first.flatMap { $0.posterURL ?? $0.backdropURL }, followsFocus: true)
        .task(id: router.libraryRefreshEpoch) {
            await reload()
        }
    }

    private func reload() async {
        loadGeneration &+= 1
        let generation = loadGeneration
        let targetLimit = min(200, max(pageSize, collections.count))

        if collections.isEmpty {
            isLoading = true
        }
        errorMessage = nil

        do {
            let response = try await session.client.listCollections(limit: targetLimit, offset: 0)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            collections = response.collections
            totalCount = response.total
            nextOffset = response.collections.count
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            errorMessage = error.localizedDescription
        }

        if generation == loadGeneration {
            isLoading = false
        }
    }

    private func loadMore() async {
        guard !isLoadingMore, hasMore else { return }
        let generation = loadGeneration
        isLoadingMore = true
        defer {
            if generation == loadGeneration {
                isLoadingMore = false
            }
        }

        do {
            let response = try await session.client.listCollections(limit: pageSize, offset: nextOffset)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            let existingIDs = Set(collections.map(\.id))
            let newItems = response.collections.filter { !existingIDs.contains($0.id) }
            collections.append(contentsOf: newItems)
            totalCount = response.total
            nextOffset += response.collections.count
        } catch {
            // Keep existing grid stable on transient pagination error.
        }
    }
}
