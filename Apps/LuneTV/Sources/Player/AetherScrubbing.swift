import CoreGraphics
import ImageIO
import LuneKit
import LuneUI
import SwiftUI
import UIKit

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

// MARK: - Siri Remote Touch Surface & Click Observer

/// Raw Siri Remote input that SwiftUI's `.onMoveCommand` flattens away.
///
/// `.onMoveCommand` fires for both a click on the clickpad ring (an arrow *press*) and a swipe the
/// focus engine turns into a move, so it can't tell "skip 10 s" from "the thumb slid". This view
/// installs two observers on its window (an ancestor of whatever is focused, so it sees every
/// remote event):
/// - a pan recogniser on indirect touches, reporting horizontal translation + velocity for
///   continuous scrubbing;
/// - a press observer that records when an arrow press began and then fails, so it never
///   cancels or delays the press SwiftUI is about to turn into a move command.
/// Both recognise simultaneously with the focus engine and never cancel touches.
struct RemoteInputObserver: UIViewRepresentable {
    enum PanPhase {
        case began(horizontal: Bool)
        case changed(deltaX: CGFloat, velocityX: CGFloat)
        case ended
    }

    var onPan: @MainActor (PanPhase) -> Void
    var onArrowPress: @MainActor (UIPress.PressType) -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        context.coordinator.onPan = onPan
        context.coordinator.onArrowPress = onArrowPress
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPan: onPan, onArrowPress: onArrowPress)
    }

    static func dismantleUIView(_ view: ObserverView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ObserverView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window {
                coordinator?.attach(to: window)
            } else {
                coordinator?.detach()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onPan: @MainActor (PanPhase) -> Void
        var onArrowPress: @MainActor (UIPress.PressType) -> Void

        private weak var window: UIWindow?
        private lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            pan.allowedPressTypes = []
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = self
            return pan
        }()
        private lazy var arrows: ArrowPressObserver = {
            let observer = ArrowPressObserver { [weak self] type in self?.onArrowPress(type) }
            observer.delegate = self
            return observer
        }()

        init(onPan: @escaping @MainActor (PanPhase) -> Void, onArrowPress: @escaping @MainActor (UIPress.PressType) -> Void) {
            self.onPan = onPan
            self.onArrowPress = onArrowPress
        }

        func attach(to window: UIWindow) {
            guard self.window !== window else { return }
            detach()
            self.window = window
            window.addGestureRecognizer(pan)
            window.addGestureRecognizer(arrows)
        }

        func detach() {
            window?.removeGestureRecognizer(pan)
            window?.removeGestureRecognizer(arrows)
            window = nil
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let view = recognizer.view
            switch recognizer.state {
            case .began:
                let v = recognizer.velocity(in: view)
                let t = recognizer.translation(in: view)
                let dx = abs(t.x) + abs(v.x) * 0.01
                let dy = abs(t.y) + abs(v.y) * 0.01
                onPan(.began(horizontal: dx >= dy))
                recognizer.setTranslation(.zero, in: view)
            case .changed:
                let t = recognizer.translation(in: view)
                recognizer.setTranslation(.zero, in: view)
                onPan(.changed(deltaX: t.x, velocityX: recognizer.velocity(in: view).x))
            case .ended, .cancelled, .failed:
                onPan(.ended)
            default:
                break
            }
        }

        nonisolated func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }

    /// Notes when a left/right arrow press begins, then fails so the press goes on to SwiftUI.
    final class ArrowPressObserver: UIGestureRecognizer {
        private let onPress: @MainActor (UIPress.PressType) -> Void

        init(onPress: @escaping @MainActor (UIPress.PressType) -> Void) {
            self.onPress = onPress
            super.init(target: nil, action: nil)
            allowedPressTypes = [
                NSNumber(value: UIPress.PressType.leftArrow.rawValue),
                NSNumber(value: UIPress.PressType.rightArrow.rawValue),
            ]
            allowedTouchTypes = []
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            for press in presses where press.type == .leftArrow || press.type == .rightArrow {
                onPress(press.type)
            }
            state = .failed
        }
    }
}

// MARK: - Scrub Preview

/// Trickplay thumbnail + target timecode floating above the scrubber playhead while scrubbing.
/// Without trickplay sheets it shows just the timecode bubble.
struct TrickplayScrubPreview: View {
    let tile: CGImage?
    let hasTrickplay: Bool
    let aspectRatio: CGFloat
    let targetTime: Double
    let currentTime: Double

    static let thumbWidth: CGFloat = 384

    var body: some View {
        VStack(spacing: 10) {
            if hasTrickplay {
                ZStack {
                    Color.black
                    if let tile {
                        Image(decorative: tile, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: .fill)
                    }
                }
                .frame(width: Self.thumbWidth, height: Self.thumbWidth / max(aspectRatio, 0.1))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.55), radius: 18, y: 6)
            }

            HStack(spacing: 8) {
                Text(DetailFormatting.timecode(ms: Int64(max(0, targetTime) * 1000)))
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(LuneColor.ink)
                let delta = targetTime - currentTime
                if abs(delta) >= 1 {
                    Text("\(delta < 0 ? "−" : "+")\(DetailFormatting.timecode(ms: Int64(abs(delta) * 1000)))")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                }
            }
            .luneTabular()
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: Capsule())
        }
        .allowsHitTesting(false)
    }
}
