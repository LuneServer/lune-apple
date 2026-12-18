import CoreGraphics
import CoreImage
import SwiftUI

/// The screen-lit room (lune-brand "The Screen-Lit Room"): the picture in front of you, blurred
/// far past recognition and veiled with the canvas, behind the whole app. Mount one behind the
/// signed-in `TabView`, with the same `LuneAmbientFocus` in the environment, so the sidebar and
/// tab-bar glass take its colour too.
///
/// **Cost.** Nothing is blurred per frame. The artwork is decoded at `LuneAmbient.decodeLongEdge`
/// through the artwork provider, then blurred, saturated and veiled once, off the main thread,
/// into a `256px` bitmap that is stretched over the screen. At rest the room is a single
/// full-screen image; a change cross-fades two (at most `LuneAmbient.maxLayers`) for `700ms`.
///
/// **Still Room.** Under Reduce Motion a new picture swaps in without the cross-fade.
public struct LuneAmbientWash: View {
    private let focus: LuneAmbientFocus

    @Environment(\.luneArtworkProvider) private var provider
    @Environment(\.luneArtworkFetcher) private var fetcher
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(focus: LuneAmbientFocus) {
        self.focus = focus
    }

    private struct LoadKey: Equatable {
        let path: String?
        let size: CGSize
        let isDark: Bool
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        LuneAmbientLayersView(focus: focus)
            // Measured inside `ignoresSafeArea()`, so `washFrame` is the full screen the room is
            // drawn over. Measured outside, it was the safe-area frame (80pt / 60pt in on tvOS),
            // and every `LuneAmbientWashSlice` drew an inset, rescaled copy of the room: a box
            // in hero feet and the library band.
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                focus.washFrame = frame
            }
            .ignoresSafeArea()
            .task(id: LoadKey(path: focus.committedPath, size: focus.washFrame.size, isDark: isDark)) {
                await load(path: focus.committedPath, size: focus.washFrame.size, isDark: isDark)
            }
            // Render the next picture while it is still on its way (the hero decoding it, focus
            // resting on a card), so the room is ready to change the moment it commits.
            .task(id: LoadKey(path: focus.upcomingPath, size: focus.washFrame.size, isDark: isDark)) {
                await prepare(path: focus.upcomingPath, size: focus.washFrame.size, isDark: isDark)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func load(path: String?, size: CGSize, isDark: Bool) async {
        guard size.width > 0, size.height > 0 else { return }
        guard let path, !path.isEmpty else {
            focus.present(.canvas, reduceMotion: reduceMotion)
            return
        }
        // The previous picture stays up until this one is ready (lune-web `Ambient.tsx`).
        let rendered = await render(path: path, size: size, isDark: isDark)
        guard !Task.isCancelled else { return }
        // The artwork failed to load: settle to the plain canvas rather than leave the previous
        // title's colour up behind this one.
        focus.present(rendered.map { .image($0) } ?? .canvas, reduceMotion: reduceMotion)
    }

    /// Renders `path` into the cache without showing it. Waits a beat first, so a fast swipe
    /// across a row doesn't render every card it passes.
    private func prepare(path: String?, size: CGSize, isDark: Bool) async {
        guard size.width > 0, size.height > 0, let path, !path.isEmpty else { return }
        try? await Task.sleep(for: LuneAmbient.prepareRest)
        guard !Task.isCancelled else { return }
        _ = await render(path: path, size: size, isDark: isDark)
    }

    private func render(path: String, size: CGSize, isDark: Bool) async -> CGImage? {
        let key = LuneAmbientRenderKey(path: path, size: size, isDark: isDark)
        let provider = provider
        let fetcher = fetcher
        return await focus.render(key) {
            let edge = LuneAmbient.decodeLongEdge
            let decodeSize = CGSize(width: edge, height: edge)
            let tiny: CGImage?
            if let provider {
                tiny = await provider.artwork(for: path, pixelSize: decodeSize, fill: false)
            } else {
                tiny = await decodeFetched(path: path, fetcher: fetcher, pixelSize: decodeSize, fill: false)
            }
            guard let tiny else { return nil }
            let recipe = LuneAmbientRenderer.Recipe(roomSize: key.size, isDark: isDark)
            return await Task.detached(priority: .userInitiated) {
                LuneAmbientRenderer.render(tiny, recipe: recipe)
            }.value
        }
    }
}

/// The room exactly as it looks behind this view, for a band that must hide what scrolls under
/// it without hiding the room (the tvOS library preview band). Lines up with the full-screen
/// `LuneAmbientWash` and cross-fades with it. Plain canvas when no room is mounted.
public struct LuneAmbientWashSlice: View {
    @Environment(LuneAmbientFocus.self) private var focus: LuneAmbientFocus?
    @State private var origin: CGPoint = .zero

    public init() {}

    public var body: some View {
        if let focus, focus.washFrame.width > 0 {
            Color.clear
                .overlay(alignment: .topLeading) {
                    LuneAmbientLayersView(focus: focus)
                        .frame(width: focus.washFrame.width, height: focus.washFrame.height)
                        .offset(x: focus.washFrame.minX - origin.x, y: focus.washFrame.minY - origin.y)
                }
                .clipped()
                .onGeometryChange(for: CGPoint.self) { proxy in
                    proxy.frame(in: .global).origin
                } action: { newOrigin in
                    origin = newOrigin
                }
                // A slice fills its host edge to edge, safe area included: the bands it sits in
                // (hero feet, the library band) run full-bleed, and a slice inset by the 80pt / 60pt
                // TV safe area showed as a box inside them.
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            LuneColor.canvas
                .ignoresSafeArea()
        }
    }
}

/// A full-bleed page background inside the signed-in shell: lets the room show through, or the
/// plain canvas where no room is mounted (previews, covers outside the shell).
///
/// On tvOS the page is simply clear over the one `LuneAmbientWash` behind the `TabView`. On iOS
/// and iPadOS it draws the room itself (a `LuneAmbientWashSlice`), so a page sliding in over
/// another during a navigation push stays opaque instead of showing the page beneath through it.
public struct LuneAmbientBackground: View {
    @Environment(LuneAmbientFocus.self) private var focus: LuneAmbientFocus?

    public init() {}

    public var body: some View {
        if focus == nil {
            LuneColor.canvas
        } else {
            #if os(tvOS)
            Color.clear
            #else
            LuneAmbientWashSlice()
            #endif
        }
    }
}

/// The canvas plus the picture stack. Each picture is already the finished wash, so this is just
/// one stretched image at rest.
struct LuneAmbientLayersView: View {
    let focus: LuneAmbientFocus

    var body: some View {
        ZStack {
            // Only needed until a picture has fully covered it.
            if focus.layers.first?.isSettled != true {
                LuneColor.canvas
            }
            ForEach(focus.layers) { layer in
                layerView(layer)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .clipped()
    }

    @ViewBuilder
    private func layerView(_ layer: LuneAmbientLayer) -> some View {
        switch layer.content {
        case let .image(image):
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.medium)
        case .canvas:
            LuneColor.canvas
        }
    }
}

// MARK: - Rendering

/// Turns a tiny decoded picture into the finished wash bitmap: overfilled, saturated, blurred and
/// veiled with the canvas, at `LuneAmbient.renderLongEdge` in the room's aspect ratio.
enum LuneAmbientRenderer {
    struct Recipe: Sendable {
        let roomSize: CGSize
        let isDark: Bool
    }

    /// Filters run on the CPU in gamma-encoded sRGB, like CSS `filter`: the image is about 256×144,
    /// so this costs a millisecond or two and never competes with the GPU for scrolling.
    private static let context: CIContext = {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CIContext(options: [
            .workingColorSpace: srgb,
            .outputColorSpace: srgb,
            .useSoftwareRenderer: true,
            .cacheIntermediates: false,
        ])
    }()

    nonisolated static func render(_ source: CGImage, recipe: Recipe) -> CGImage? {
        let room = recipe.roomSize
        guard room.width > 0, room.height > 0, source.width > 0, source.height > 0 else { return nil }

        // Output in the room's aspect ratio, long edge `renderLongEdge`.
        let long = LuneAmbient.renderLongEdge
        let outWidth = room.width >= room.height ? long : max(1, (long * room.width / room.height).rounded())
        let outHeight = room.width >= room.height ? max(1, (long * room.height / room.width).rounded()) : long
        let outRect = CGRect(x: 0, y: 0, width: outWidth, height: outHeight)

        // Cover the room, then overfill it by `overscale`, centred.
        let sourceWidth = CGFloat(source.width)
        let sourceHeight = CGFloat(source.height)
        let scale = max(outWidth / sourceWidth, outHeight / sourceHeight) * LuneAmbient.overscale
        let transform = CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(
                translationX: (outWidth - sourceWidth * scale) / 2,
                y: (outHeight - sourceHeight * scale) / 2
            ))

        // The blur is specified in points; convert to output pixels.
        let sigma = LuneAmbient.blurRadius * outWidth / room.width

        let filtered = CIImage(cgImage: source)
            .clampedToExtent()
            .transformed(by: transform)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: LuneAmbient.saturation])
            .applyingGaussianBlur(sigma: sigma)
            .cropped(to: outRect)

        guard let art = context.createCGImage(filtered, from: outRect),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(
                  data: nil,
                  width: Int(outWidth),
                  height: Int(outHeight),
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return nil
        }

        bitmap.draw(art, in: outRect)

        // The picture sits over the canvas at `opacity`, under a veil of canvas at `veil`. Both
        // are canvas over the picture, so they fold into one gradient: canvas at
        // `1 − opacity × (1 − veil)`, drawn top (y = height) to bottom (y = 0).
        let opacity = LuneAmbient.opacity(dark: recipe.isDark)
        let canvas = LuneColor.canvasCGColor(dark: recipe.isDark)
        let colors = LuneAmbient.veil(dark: recipe.isDark).compactMap { veil in
            canvas.copy(alpha: 1 - opacity * (1 - veil))
        }
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: colors as CFArray,
            locations: LuneAmbient.veilLocations
        ) {
            bitmap.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: outHeight),
                end: CGPoint(x: 0, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        if recipe.isDark {
            capBrightness(bitmap, canvas: canvas, rect: outRect)
        }
        return bitmap.makeImage()
    }

    /// Dark only: the veil alone keeps a film's room dark, but very bright artwork (pastel anime,
    /// snow, daylight) still lit the room a light lavender on a TV, and white type over it lost
    /// its contrast. If the room's bright end (95th-percentile luma) is above
    /// `LuneAmbient.darkLumaCap`, the whole room is dimmed toward the canvas until it fits, so it
    /// keeps its colour and shape but never its glare.
    private static func capBrightness(_ bitmap: CGContext, canvas: CGColor, rect: CGRect) {
        guard let data = bitmap.data else { return }
        let width = bitmap.width
        let height = bitmap.height
        let rowBytes = bitmap.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: rowBytes * height)

        var histogram = [Int](repeating: 0, count: 256)
        for y in 0..<height {
            let row = pixels + y * rowBytes
            for x in 0..<width {
                let px = row + x * 4
                let luma = 0.2126 * Double(px[0]) + 0.7152 * Double(px[1]) + 0.0722 * Double(px[2])
                histogram[min(255, Int(luma))] += 1
            }
        }
        let target = Int(Double(width * height) * 0.95)
        var seen = 0
        var p95 = 0
        for (level, count) in histogram.enumerated() {
            seen += count
            if seen >= target { p95 = level; break }
        }

        let bright = Double(p95) / 255
        let cap = LuneAmbient.darkLumaCap
        guard bright > cap else { return }
        // Canvas at alpha `a` over the room scales it toward the (near-black) canvas by `1 − a`.
        bitmap.setFillColor(canvas.copy(alpha: 1 - cap / bright) ?? canvas)
        bitmap.fill(rect)
    }
}
