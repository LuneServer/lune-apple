import SwiftUI
import LuneKit
import LuneUI

// Up Next's shrinking picture, shared by the Apple TV and iPhone / iPad players (like lune-web's
// `TheaterPlayer`): when the closing credits start (or the file ends) the episode's picture shrinks
// into a rounded card in the top-left corner and keeps playing, over the next episode's backdrop.
// Each app draws its own details and buttons on top (`UpNextOverlayView` on tvOS,
// `PlayerUpNextOverlay` on iOS).

/// Full-screen backdrop of the next episode, drawn beneath the shrunk picture.
struct UpNextBackdrop: View {
    let nextEpisode: MediaItemSummaryDTO

    var body: some View {
        ZStack {
            LuneColor.scrimInk
            LuneArtworkImage(
                path: nextEpisode.backdropURL ?? nextEpisode.posterURL,
                contentMode: .fill,
                alignment: .top,
                fallbackMarkSize: UpNextPictureLayout.backdropMarkSize
            )
            LinearGradient(
                stops: [
                    .init(color: LuneColor.scrimInk, location: 0),
                    .init(color: LuneColor.scrimInk.opacity(0.8), location: 0.35),
                    .init(color: .clear, location: 0.75),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                stops: [
                    .init(color: LuneColor.scrimInk, location: 0),
                    .init(color: LuneColor.scrimInk.opacity(0.3), location: 0.35),
                    .init(color: .clear, location: 0.6),
                ],
                startPoint: .bottom,
                endPoint: .top
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// Where the shrunk picture goes, in full-screen coordinates.
struct UpNextPictureLayout: Equatable {
    var origin: CGPoint
    var width: CGFloat
    var cornerRadius: CGFloat = LuneRadius.md

    #if os(tvOS)
    static let backdropMarkSize: CGFloat = 96
    /// A 560 pt wide card at the top-left corner of the safe area.
    static let standard = UpNextPictureLayout(origin: CGPoint(x: 80, y: 60), width: 560)
    #else
    static let backdropMarkSize: CGFloat = 48
    /// Until the host has measured the screen (`touch(safeAreaSize:safeArea:)`).
    static let standard = UpNextPictureLayout(origin: CGPoint(x: 20, y: 20), width: 280)

    /// iPhone / iPad: about a third of the screen wide, inset from the top-leading corner of the
    /// safe area (clear of the Dynamic Island in landscape).
    /// `safeAreaSize` and `safeArea` come from a view that respects the safe area; the result is
    /// in full-screen coordinates, like the picture it moves.
    static func touch(safeAreaSize: CGSize, safeArea: EdgeInsets) -> UpNextPictureLayout {
        let screen = CGSize(
            width: safeAreaSize.width + safeArea.leading + safeArea.trailing,
            height: safeAreaSize.height + safeArea.top + safeArea.bottom
        )
        let isLarge = min(screen.width, screen.height) >= 600
        let margin: CGFloat = isLarge ? 32 : 20
        let width = min(isLarge ? 520 : 320, max(200, screen.width * 0.34))
        return UpNextPictureLayout(
            origin: CGPoint(x: safeArea.leading + margin, y: safeArea.top + margin),
            width: width
        )
    }
    #endif

    /// The rectangle the video draws in (aspect fit) inside `container`.
    static func videoRect(in container: CGSize, videoSize: CGSize?) -> CGRect {
        guard let videoSize, videoSize.width > 0, videoSize.height > 0,
              container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let aspect = videoSize.width / videoSize.height
        let width = min(container.width, container.height * aspect)
        let height = min(container.height, container.width / aspect)
        return CGRect(
            x: (container.width - width) / 2,
            y: (container.height - height) / 2,
            width: width,
            height: height
        )
    }
}

/// Shrinks a full-screen player picture into the Up Next corner card: clipped to the video's
/// own frame (no letterbox bars) with rounded corners, scaled and moved to the top-left.
private struct UpNextPictureModifier: ViewModifier {
    let isActive: Bool
    let videoSize: CGSize?
    let layout: UpNextPictureLayout

    @State private var containerSize: CGSize = .zero

    func body(content: Content) -> some View {
        let rect = UpNextPictureLayout.videoRect(in: containerSize, videoSize: videoSize)
        let scale = isActive && rect.width > 0 ? layout.width / rect.width : 1
        let offset = isActive
            ? CGSize(
                width: layout.origin.x - rect.minX * scale,
                height: layout.origin.y - rect.minY * scale
            )
            : .zero

        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { containerSize = $0 }
            .mask {
                // In unscaled coordinates, so the corner radius is divided by the scale.
                Color.clear
                    .overlay(alignment: .topLeading) {
                        RoundedRectangle(
                            cornerRadius: isActive ? layout.cornerRadius / scale : 0,
                            style: .continuous
                        )
                        .frame(
                            width: isActive ? rect.width : containerSize.width,
                            height: isActive ? rect.height : containerSize.height
                        )
                        .offset(x: isActive ? rect.minX : 0, y: isActive ? rect.minY : 0)
                    }
            }
            .scaleEffect(scale, anchor: .topLeading)
            .offset(offset)
            .shadow(color: .black.opacity(isActive ? 0.5 : 0), radius: 24, y: 10)
            .animation(.smooth(duration: 0.55), value: isActive)
    }
}

extension View {
    /// Shrinks this player picture into the Up Next corner card while `isActive`.
    ///
    /// Apply it *before* `.ignoresSafeArea()`: a modifier after it only sees the safe-area frame
    /// (1760 × 960 pt on tvOS), so its mask would trim the full-screen picture and the card would
    /// be placed and cropped in the wrong coordinates.
    func upNextPicture(
        isActive: Bool,
        videoSize: CGSize?,
        layout: UpNextPictureLayout = .standard
    ) -> some View {
        modifier(UpNextPictureModifier(isActive: isActive, videoSize: videoSize, layout: layout))
    }
}
