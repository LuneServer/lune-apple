import CoreGraphics
import Foundation
import LuneKit

/// Coordinates updating the shared tvOS Top Shelf snapshot and cached 16:9 JPEG artwork
/// off the main actor. Rapid updates coalesce so only the latest Continue Watching state
/// is written to the App Group container.
actor TopShelfSync {
    static let shared = TopShelfSync()

    private let store: TopShelfStore
    private var inFlightTask: Task<Void, Never>?

    init(store: TopShelfStore = TopShelfStore()) {
        self.store = store
    }

    func sync(
        continueItems: [ContinueWatchingItemDTO],
        nextUpItems: [NextUpItemDTO],
        combineNextUp: Bool,
        fetchArtwork: @escaping @Sendable (String) async -> Data?
    ) {
        inFlightTask?.cancel()

        let (snapshot, artworkPathsByFilename) = TopShelfStore.buildSnapshotPayload(
            continueItems: continueItems,
            nextUpItems: nextUpItems,
            combineNextUp: combineNextUp
        )

        if snapshot.isEmpty {
            store.clear()
            return
        }

        let entries = snapshot.sections.flatMap(\.items)
        let store = self.store
        inFlightTask = Task.detached(priority: .utility) {
            let newImages: [String: Data] = await withTaskGroup(of: [(String, Data)].self) { group in
                for entry in entries {
                    guard let baseFilename = entry.imageFilename,
                          let path = artworkPathsByFilename[baseFilename]
                    else {
                        continue
                    }
                    let needsBase = !store.hasCachedImage(filename: baseFilename)
                    let needsCard = entry.cardImageFilename.map { !store.hasCachedImage(filename: $0) } ?? false
                    guard needsBase || needsCard else { continue }

                    group.addTask {
                        guard !Task.isCancelled else { return [] }
                        // Reuse already-cached base JPEG from disk when only the card overlay
                        // changed (e.g. remaining time updated).
                        let rawData: Data?
                        if !needsBase, let cachedURL = store.imageURL(for: baseFilename),
                           let diskData = try? Data(contentsOf: cachedURL) {
                            rawData = diskData
                        } else {
                            // Top Shelf base images render at 1920×1080; card-only fallbacks at 1280×720.
                            let targetWidth: CGFloat = needsBase ? 1920 : 1280
                            rawData = await fetchArtwork(ArtworkSizing.sizedPath(path, pixelWidth: targetWidth))
                        }
                        guard !Task.isCancelled, let raw = rawData else { return [] }

                        var outputs: [(String, Data)] = []
                        if needsBase {
                            let prepared = TopShelfImageProcessor.prepareHDTVJPEG(from: raw) ?? raw
                            outputs.append((baseFilename, prepared))
                        }
                        if needsCard, let cardFilename = entry.cardImageFilename {
                            let cardJPEG = TopShelfImageProcessor.prepareShelfCardJPEG(
                                from: raw,
                                title: entry.carouselTitle ?? entry.title,
                                subtitle: entry.cardSubtitle,
                                badge: entry.cardBadge,
                                hasProgress: entry.playbackProgress > 0
                            ) ?? raw
                            outputs.append((cardFilename, cardJPEG))
                        }
                        return outputs
                    }
                }

                var collected: [String: Data] = [:]
                for await pairs in group {
                    for (filename, data) in pairs {
                        collected[filename] = data
                    }
                }
                return collected
            }

            guard !Task.isCancelled else { return }
            try? store.save(snapshot: snapshot, newImages: newImages)
        }
    }

    func clear() {
        inFlightTask?.cancel()
        inFlightTask = nil
        store.clear()
    }
}
