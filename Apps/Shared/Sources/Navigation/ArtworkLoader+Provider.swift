import CoreGraphics
import LuneKit
import LuneUI

/// Bridges `LuneKit.ArtworkLoader` (decoded, downsampled, RAM + disk cached) into
/// `LuneUI.LuneArtworkImage` without LuneUI depending on LuneKit.
extension ArtworkLoader: @retroactive LuneArtworkProviding {
    public nonisolated func cachedArtwork(for path: String, pixelSize: CGSize, fill: Bool) -> CGImage? {
        cachedImage(for: path, pixelSize: pixelSize, fill: fill)
    }

    public func artwork(for path: String, pixelSize: CGSize, fill: Bool) async -> CGImage? {
        try? await loadImage(for: path, pixelSize: pixelSize, fill: fill)
    }
}
