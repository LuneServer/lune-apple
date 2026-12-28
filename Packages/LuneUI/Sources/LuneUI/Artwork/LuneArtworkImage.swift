import SwiftUI
import UIKit

/// Lightweight, `LuneKit`-independent artwork fetcher closure injected via
/// `Environment(\.luneArtworkFetcher)`. Fallback for hierarchies without a
/// `luneArtworkProvider` (e.g. UIKit-hosted player panels).
public typealias ArtworkFetcher = @Sendable (String) async -> Data?

private struct LuneArtworkFetcherKey: EnvironmentKey {
    static let defaultValue: ArtworkFetcher = { _ in nil }
}

public extension EnvironmentValues {
    /// Closure used by `LuneArtworkImage` and card components to asynchronously fetch
    /// image data for a server-relative or absolute artwork path.
    var luneArtworkFetcher: ArtworkFetcher {
        get { self[LuneArtworkFetcherKey.self] }
        set { self[LuneArtworkFetcherKey.self] = newValue }
    }
}

public extension EnvironmentValues {
    /// Set while a lazy grid is being scrolled to a title: artwork then takes its size just after
    /// the layout pass. Taken within it, every card the jump brings in starts the pass again, and
    /// on iOS that can go round for good and freeze the app.
    @Entry var luneArtworkSizesAfterLayout = false
}

/// Async artwork view with smooth fade-in transition, Graphite (`#141417`) placeholder,
/// and Horizon mark or monogram fallback.
///
/// Artwork is decoded off the main thread at the pixel size the view is laid out at
/// (via `Environment(\.luneArtworkProvider)`, or `luneArtworkFetcher` + ImageIO), and a
/// RAM-cache hit is drawn on the first frame without a fade.
public struct LuneArtworkImage: View {
    public let path: String?
    public let contentMode: ContentMode
    public let alignment: Alignment
    public let fallbackMonogram: String?
    public let fallbackMarkSize: CGFloat
    /// Point size of a fixed-frame caller. Before the first layout pass the view's size is
    /// unknown, so without this the RAM-cache lookup misses on frame one and the placeholder
    /// shows (then the art fades in over it) even for artwork that is already decoded.
    public let knownSize: CGSize?
    /// Called with the path once its artwork is on screen (as its cross-fade starts), so the room
    /// can change with the picture rather than ahead of it.
    public let onShown: (@MainActor (String) -> Void)?

    @Environment(\.luneArtworkProvider) private var provider
    @Environment(\.luneArtworkFetcher) private var fetcher
    @Environment(\.displayScale) private var displayScale
    @Environment(\.luneArtworkSizesAfterLayout) private var sizesAfterLayout
    @State private var loadedImage: CGImage?
    @State private var pointSize: CGSize = .zero

    public init(
        path: String?,
        contentMode: ContentMode = .fill,
        alignment: Alignment = .top,
        fallbackMonogram: String? = nil,
        fallbackMarkSize: CGFloat = 44,
        knownSize: CGSize? = nil,
        onShown: (@MainActor (String) -> Void)? = nil
    ) {
        self.path = path
        self.contentMode = contentMode
        self.alignment = alignment
        self.fallbackMonogram = fallbackMonogram
        self.fallbackMarkSize = fallbackMarkSize
        self.knownSize = knownSize
        self.onShown = onShown
    }

    private struct LoadKey: Hashable {
        let path: String?
        let pixelSize: CGSize
    }

    /// Device-pixel size the artwork is drawn at, bucketed to 8 px so tiny layout
    /// differences don't trigger reloads.
    private var pixelSize: CGSize {
        Self.pixelSize(forPointSize: pointSize == .zero ? (knownSize ?? .zero) : pointSize, displayScale: displayScale)
    }

    /// The decode size (and so the cache key) `LuneArtworkImage` uses for a view laid out at
    /// `pointSize`. Prefetchers must use this to warm exactly the entry the view will read.
    ///
    /// Bucketed to 8 px so sub-point layout jitter doesn't trigger reloads without pushing
    /// rendered widths past the server's width buckets (`160`, `360`, `720`, `1280`, `1920`,
    /// `2560` — all multiples of 8).
    public static func pixelSize(forPointSize pointSize: CGSize, displayScale: CGFloat) -> CGSize {
        guard pointSize.width > 0, pointSize.height > 0 else { return .zero }
        let scale = max(displayScale, 1)
        return CGSize(
            width: ((pointSize.width * scale) / 8).rounded(.up) * 8,
            height: ((pointSize.height * scale) / 8).rounded(.up) * 8
        )
    }

    private var isFill: Bool { contentMode == .fill }

    /// The image to draw: the loaded one, else a synchronous RAM-cache hit so lazily recycled
    /// cards and revisited screens show artwork on their first frame.
    private var displayedImage: CGImage? {
        if let loadedImage { return loadedImage }
        guard let provider, let path, !path.isEmpty, pixelSize != .zero else { return nil }
        return provider.cachedArtwork(for: path, pixelSize: pixelSize, fill: isFill)
    }

    public var body: some View {
        placeholder
            .overlay(alignment: alignment) {
                if let image = displayedImage {
                    // Each decoded image gets its own identity, so swapping images
                    // cross-fades old to new, and the first image fades in over the
                    // placeholder. It is inserted at opacity 0, never shown at full
                    // opacity for a frame before the fade.
                    Image(decorative: image, scale: max(displayScale, 1))
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .id(ObjectIdentifier(image))
                        .transition(.opacity)
                }
            }
            .clipped()
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                if sizesAfterLayout {
                    Task { @MainActor in pointSize = newSize }
                } else {
                    pointSize = newSize
                }
            }
            .task(id: LoadKey(path: path, pixelSize: pixelSize)) {
                await loadArtwork()
            }
    }

    @ViewBuilder
    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [LuneColor.elevated, LuneColor.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let fallbackMonogram, !fallbackMonogram.isEmpty {
                // Titles wrap and shrink to fit small cards instead of running off the edge.
                Text(fallbackMonogram)
                    .font(.system(size: fallbackMarkSize * 0.9, weight: .semibold))
                    .foregroundStyle(LuneColor.inkMuted)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.3)
                    .padding(max(6, min(pointSize.width, pointSize.height) * 0.1))
            } else {
                LuneHorizonMark(
                    size: fallbackMarkSize,
                    includeClearspace: false,
                    monochromeColor: LuneColor.inkMuted.opacity(0.32)
                )
            }
        }
        // Placeholder art is decoration: it stays in the tree under the loaded image, and its
        // mark ("Lune") was being read as the name of every card.
        .accessibilityHidden(true)
    }

    private func loadArtwork() async {
        guard let path, !path.isEmpty else {
            loadedImage = nil
            return
        }
        // Wait for the first layout pass so the decode matches the drawn size.
        let targetSize = pixelSize
        guard targetSize != .zero else { return }

        // Keep showing the previous image while the next one loads, then cross-fade,
        // instead of dropping back to the placeholder in between.
        let started = ContinuousClock.now
        let fill = isFill
        let decoded: CGImage?
        if let provider {
            decoded = await provider.artwork(for: path, pixelSize: targetSize, fill: fill)
        } else {
            decoded = await decodeFetched(path: path, fetcher: fetcher, pixelSize: targetSize, fill: fill)
        }
        guard !Task.isCancelled else { return }

        guard let decoded else {
            withAnimation(.easeOut(duration: 0.24)) { loadedImage = nil }
            return
        }
        // Same bitmap (e.g. a cache hit already drawn via `displayedImage`): nothing to animate.
        if let loadedImage, loadedImage === decoded {
            onShown?(path)
            return
        }

        // A first image served straight from cache shows at once; a fade there would just
        // make cards blink as lazy stacks recycle them.
        let isInstantFirstLoad = loadedImage == nil && ContinuousClock.now - started < .milliseconds(50)
        if isInstantFirstLoad {
            loadedImage = decoded
        } else {
            withAnimation(LuneMotion.artworkSwap) { loadedImage = decoded }
        }
        onShown?(path)
    }
}

nonisolated func decodeFetched(
    path: String,
    fetcher: ArtworkFetcher,
    pixelSize: CGSize,
    fill: Bool
) async -> CGImage? {
    guard let data = await fetcher(path), !data.isEmpty else { return nil }
    return await Task.detached(priority: .userInitiated) {
        LuneImageDownsampler.downsample(data: data, targetPixelSize: pixelSize, fill: fill)
    }.value
}
