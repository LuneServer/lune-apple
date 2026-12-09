import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LuneKit

@Suite("TopShelfStore & Deep Links")
struct TopShelfStoreTests {
    @Test("Deep link round-trips item and play URLs")
    func deepLinkRoundTrip() {
        let itemLink = TopShelfDeepLink.item(id: "item-123")
        #expect(itemLink.url.absoluteString == "lune://item?id=item-123")
        #expect(TopShelfDeepLink(url: itemLink.url) == itemLink)

        let playLink = TopShelfDeepLink.play(id: "ep_42")
        #expect(playLink.url.absoluteString == "lune://play?id=ep_42")
        #expect(TopShelfDeepLink(url: playLink.url) == playLink)
    }

    @Test("Deep link rejects unknown schemes, hosts, or blank IDs")
    func deepLinkValidation() {
        #expect(TopShelfDeepLink(url: URL(string: "https://example.com/item?id=1")!) == nil)
        #expect(TopShelfDeepLink(url: URL(string: "lune://unknown?id=1")!) == nil)
        #expect(TopShelfDeepLink(url: URL(string: "lune://play?id=" )!) == nil)
        #expect(TopShelfDeepLink(url: URL(string: "lune://item")!) == nil)
    }

    @Test("Snapshot payload merges Continue Watching and Next Up when combineNextUp is true")
    func buildCombinedPayload() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let earlier = Date(timeIntervalSince1970: 1_699_990_000)
        let movie = makeSummary(
            id: "mov-1",
            kind: "movie",
            title: "Blade Runner",
            backdropURL: "/api/v1/items/mov-1/artwork/backdrop"
        )
        let episode = makeSummary(
            id: "ep-2",
            kind: "episode",
            title: "The Arrival",
            seriesTitle: "Andor",
            seasonNumber: 1,
            episodeNumber: 2,
            backdropURL: "/api/v1/items/ep-2/artwork/backdrop"
        )

        let continueItem = ContinueWatchingItemDTO(
            item: movie,
            progress: ProgressDTO(
                itemID: movie.id,
                positionMS: 30_000,
                durationMS: 100_000,
                completed: false,
                playCount: 0,
                lastPlayedAt: earlier
            )
        )
        let nextUpItem = NextUpItemDTO(
            item: episode,
            lastPlayedAt: now
        )

        let (snapshot, paths) = TopShelfStore.buildSnapshotPayload(
            continueItems: [continueItem],
            nextUpItems: [nextUpItem],
            combineNextUp: true,
            updatedAt: now
        )

        #expect(snapshot.sections.count == 1)
        #expect(snapshot.sections[0].title == "Continue Watching")
        #expect(snapshot.sections[0].items.count == 2)

        // Next Up is newer, so it comes first in combined order
        #expect(snapshot.sections[0].items[0].itemID == "ep-2")
        #expect(snapshot.sections[0].items[0].title == "Andor · S01E02")
        #expect(snapshot.sections[0].items[0].carouselTitle == "Andor")
        #expect(snapshot.sections[0].items[0].contextTitle == "Next Up · S01E02 · The Arrival")
        #expect(snapshot.sections[0].items[0].playbackProgress == 0)

        #expect(snapshot.sections[0].items[1].itemID == "mov-1")
        #expect(snapshot.sections[0].items[1].title == "Blade Runner")
        #expect(snapshot.sections[0].items[1].carouselTitle == "Blade Runner")
        #expect(snapshot.sections[0].items[1].contextTitle == "Continue Watching · 1m left")
        #expect(abs(snapshot.sections[0].items[1].playbackProgress - 0.3) < 0.001)
        #expect(paths.count == 2)
    }

    @Test("Snapshot payload splits Continue Watching and Next Up when combineNextUp is false")
    func buildSplitPayload() {
        let movie = makeSummary(id: "mov-1", kind: "movie", title: "Arrival")
        let episode = makeSummary(
            id: "ep-1",
            kind: "episode",
            title: "Pilot",
            seriesTitle: "Severance",
            seasonNumber: 1,
            episodeNumber: 1
        )
        let continueItem = ContinueWatchingItemDTO(
            item: movie,
            progress: ProgressDTO(
                itemID: movie.id,
                positionMS: 50_000,
                durationMS: 100_000,
                completed: false,
                playCount: 0,
                lastPlayedAt: Date()
            )
        )
        let nextUpItem = NextUpItemDTO(item: episode, lastPlayedAt: Date())

        let (snapshot, _) = TopShelfStore.buildSnapshotPayload(
            continueItems: [continueItem],
            nextUpItems: [nextUpItem],
            combineNextUp: false
        )

        #expect(snapshot.sections.count == 2)
        #expect(snapshot.sections[0].title == "Continue Watching")
        #expect(snapshot.sections[0].items.map { $0.itemID } == ["mov-1"])
        #expect(snapshot.sections[1].title == "Next Up")
        #expect(snapshot.sections[1].items.map { $0.itemID } == ["ep-1"])
    }

    @Test("Store saves, loads, prunes stale images, and clears cleanly")
    func storePersistenceAndPruning() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lune-topshelf-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TopShelfStore(directory: tempDir, notifySystemOnChange: false)
        let img1 = TopShelfStore.imageFilename(for: "/art/1")
        let img2 = TopShelfStore.imageFilename(for: "/art/2")

        let first = TopShelfSnapshot(sections: [
            TopShelfSection(id: "cw", title: "Continue Watching", items: [
                TopShelfEntry(id: "resume:1", itemID: "1", title: "One", playbackProgress: 0.5, imageFilename: img1)
            ])
        ])
        try store.save(snapshot: first, newImages: [img1: Data([0xFF, 0xD8, 0xFF])])

        #expect(store.loadSnapshot()?.sections.first?.items.first?.itemID == "1")
        #expect(store.hasCachedImage(filename: img1))

        // Second save replaces img1 with img2; img1 should be pruned.
        let second = TopShelfSnapshot(sections: [
            TopShelfSection(id: "cw", title: "Continue Watching", items: [
                TopShelfEntry(id: "resume:2", itemID: "2", title: "Two", playbackProgress: 0.2, imageFilename: img2)
            ])
        ])
        try store.save(snapshot: second, newImages: [img2: Data([0xFF, 0xD8, 0xFF])])

        #expect(!store.hasCachedImage(filename: img1))
        #expect(store.hasCachedImage(filename: img2))

        store.clear()
        #expect(store.loadSnapshot() == nil)
        #expect(!store.hasCachedImage(filename: img2))
    }

    @Test("HDTV image processor crops portrait poster to 16:9 JPEG")
    func imageProcessorCropsTo16x9() throws {
        // Generate a 400x600 solid PNG in memory
        let width = 400
        let height = 600
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = ctx.makeImage()!

        let pngData = NSMutableData()
        let dest = CGImageDestinationCreateWithData(pngData, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))

        let jpeg = try #require(TopShelfImageProcessor.prepareHDTVJPEG(from: pngData as Data))
        let outSource = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let outImage = try #require(CGImageSourceCreateImageAtIndex(outSource, 0, nil))
        let aspect = Double(outImage.width) / Double(outImage.height)
        #expect(abs(aspect - (16.0 / 9.0)) < 0.03)

        let cardJPEG = try #require(TopShelfImageProcessor.prepareShelfCardJPEG(
            from: pngData as Data,
            title: "Meridian Station",
            subtitle: "S02E04 · Signal Drift",
            badge: "31m left",
            hasProgress: true
        ))
        let cardSource = try #require(CGImageSourceCreateWithData(cardJPEG as CFData, nil))
        let cardImage = try #require(CGImageSourceCreateImageAtIndex(cardSource, 0, nil))
        #expect(cardImage.width == 1280)
        #expect(cardImage.height == 720)
    }

    // MARK: - Fixture Helper

    private func makeSummary(
        id: String,
        kind: String,
        title: String,
        seriesTitle: String? = nil,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        backdropURL: String? = nil
    ) -> MediaItemSummaryDTO {
        let json: [String: Any?] = [
            "id": id,
            "library_id": "lib-1",
            "kind": kind,
            "title": title,
            "series_title": seriesTitle,
            "season_number": seasonNumber,
            "episode_number": episodeNumber,
            "duration_ms": 3_600_000,
            "backdrop_url": backdropURL,
            "created_at": "2026-01-01T00:00:00Z"
        ]
        let compact = json.compactMapValues { $0 }
        let data = try! JSONSerialization.data(withJSONObject: compact)
        return try! LuneDateCoding.makeDecoder().decode(MediaItemSummaryDTO.self, from: data)
    }
}
