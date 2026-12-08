import CoreGraphics
import ImageIO
import LuneKit
import LuneUI
import SwiftUI

// MARK: - Trickplay Sprite Sheets

/// Loads and slices Lune's trickplay sprite sheets for the Aether scrubber preview.
///
/// Sheets come through `luneArtworkFetcher` (Bearer auth + `ArtworkLoader`'s disk cache) and are
/// decoded at full size off the main actor. A sheet is a grid of small thumbnails, so it must not be
/// downsampled, and only the few sheets around the scrub position are kept decoded. Tiles are
/// `CGImage.cropping(to:)` views into a decoded sheet (no copy).
@MainActor
@Observable
final class TrickplayPreviewStore {
    private(set) var info: TrickplayInfo?
    /// Bumped whenever a sheet finishes decoding, so previews waiting on it redraw.
    private(set) var revision = 0

    @ObservationIgnored private var fetcher: ArtworkFetcher?
    @ObservationIgnored private var decodedSheets: [Int: CGImage] = [:]
    @ObservationIgnored private var recentSheets: [Int] = []
    @ObservationIgnored private var loadingSheets: Set<Int> = []
    @ObservationIgnored private var failedSheets: Set<Int> = []
    @ObservationIgnored private var generation = 0

    /// A 10×10 sheet of 320×180 tiles decodes to ~23 MB; three cover the position and both neighbours.
    private static let maxDecodedSheets = 3

    func configure(_ newInfo: TrickplayInfo?, fetcher: @escaping ArtworkFetcher) {
        self.fetcher = fetcher
        guard newInfo != info else { return }
        info = newInfo
        generation += 1
        decodedSheets.removeAll()
        recentSheets.removeAll()
        loadingSheets.removeAll()
        failedSheets.removeAll()
        revision += 1
    }

    /// Width / height of one thumbnail, for laying out the preview before its sheet lands.
    var aspectRatio: CGFloat {
        guard let info, info.thumbWidth > 0, info.thumbHeight > 0 else { return 16.0 / 9.0 }
        return CGFloat(info.thumbWidth) / CGFloat(info.thumbHeight)
    }

    /// Thumbnail for `seconds` if its sheet is decoded. Cheap: safe to call from `body`.
    func tile(atSeconds seconds: Double) -> CGImage? {
        _ = revision
        guard let info,
              let location = info.tileLocation(info.tileIndex(atMS: Int64(max(0, seconds) * 1000))),
              let sheet = decodedSheets[location.sheet]
        else { return nil }
        return sheet.cropping(to: location.rect)
    }

    /// Starts decoding the sheet for `seconds` and its neighbours. Call when the scrub target moves.
    func prepare(aroundSeconds seconds: Double) {
        guard let info,
              let location = info.tileLocation(info.tileIndex(atMS: Int64(max(0, seconds) * 1000)))
        else { return }
        touch(location.sheet)
        for sheet in [location.sheet, location.sheet + 1, location.sheet - 1]
        where sheet >= 0 && sheet < info.sheetURLs.count {
            load(sheet: sheet, url: info.sheetURLs[sheet])
        }
    }

    private func touch(_ sheet: Int) {
        recentSheets.removeAll { $0 == sheet }
        recentSheets.insert(sheet, at: 0)
    }

    private func load(sheet: Int, url: String) {
        guard decodedSheets[sheet] == nil,
              !loadingSheets.contains(sheet),
              !failedSheets.contains(sheet),
              let fetcher
        else { return }
        loadingSheets.insert(sheet)
        let requestGeneration = generation
        Task {
            let image = await Self.decodeSheet(url: url, fetcher: fetcher)
            guard requestGeneration == generation else { return }
            loadingSheets.remove(sheet)
            guard let image else {
                failedSheets.insert(sheet)
                return
            }
            decodedSheets[sheet] = image
            if !recentSheets.contains(sheet) { recentSheets.append(sheet) }
            while recentSheets.count > Self.maxDecodedSheets, let evicted = recentSheets.popLast() {
                decodedSheets[evicted] = nil
            }
            revision += 1
        }
    }

    @concurrent
    private nonisolated static func decodeSheet(url: String, fetcher: ArtworkFetcher) async -> CGImage? {
        guard let data = await fetcher(url),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(
            source,
            0,
            [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        )
    }
}
