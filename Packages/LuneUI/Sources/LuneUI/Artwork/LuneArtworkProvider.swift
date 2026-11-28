import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Decoded, display-sized artwork source injected via `Environment(\.luneArtworkProvider)`.
///
/// Implementations return bitmaps already downsampled to `pixelSize` (device pixels) and
/// decoded off the main thread, and keep a RAM cache so `cachedArtwork` can satisfy
/// revisited screens synchronously on their first frame. Returned `CGImage`s must be
/// identity-stable for a cache hit (the same object for the same key), which
/// `LuneArtworkImage` relies on to avoid re-running its cross-fade.
public protocol LuneArtworkProviding: Sendable {
    /// Synchronous RAM-cache lookup. Must be cheap: it runs during view body evaluation.
    func cachedArtwork(for path: String, pixelSize: CGSize, fill: Bool) -> CGImage?
    /// Loads, downsamples, and decodes artwork to cover (`fill`) or fit `pixelSize`.
    func artwork(for path: String, pixelSize: CGSize, fill: Bool) async -> CGImage?
}

private struct LuneArtworkProviderKey: EnvironmentKey {
    static let defaultValue: (any LuneArtworkProviding)? = nil
}

public extension EnvironmentValues {
    /// Preferred artwork source for `LuneArtworkImage`. When `nil`, the view falls back to
    /// `luneArtworkFetcher` bytes and downsamples them itself.
    var luneArtworkProvider: (any LuneArtworkProviding)? {
        get { self[LuneArtworkProviderKey.self] }
        set { self[LuneArtworkProviderKey.self] = newValue }
    }
}

/// ImageIO downsampling shared by the `luneArtworkFetcher` fallback path.
enum LuneImageDownsampler {
    /// Decodes `data` scaled so it covers (`fill`) or fits `targetPixelSize`, never upscaling,
    /// and forces the decode now so the bitmap never inflates lazily on the main thread.
    static func downsample(data: Data, targetPixelSize: CGSize, fill: Bool) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        var maxPixel = max(targetPixelSize.width, targetPixelSize.height)
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let sw = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let sh = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           sw > 0, sh > 0, targetPixelSize.width > 0, targetPixelSize.height > 0 {
            let sx = targetPixelSize.width / sw
            let sy = targetPixelSize.height / sh
            let scale = min(1, fill ? max(sx, sy) : min(sx, sy))
            maxPixel = (max(sw, sh) * scale).rounded(.up)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(32, Int(maxPixel))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
