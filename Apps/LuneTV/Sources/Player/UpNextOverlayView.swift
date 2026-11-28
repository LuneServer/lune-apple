import SwiftUI
import LuneKit
import LuneUI

// Up Next, matching lune-web's `TheaterPlayer`: when the closing credits start (or the file ends),
// the episode's picture shrinks into a rounded card in the top-left corner and keeps playing,
// the next episode's backdrop fills the screen behind it, and its details, a filling
// "Play next in N" button and "Watch credits" sit bottom-left. `UpNextTiming` decides when.
//
// A host layers three pieces: `UpNextBackdrop` under its picture, `.upNextPicture(isActive:videoSize:)`
// on the picture itself (so the player view is never re-created), and `UpNextOverlayView` on top.

/// Full-screen backdrop of the next episode, drawn beneath the shrunk picture.
struct UpNextBackdrop: View {
    let nextEpisode: MediaItemSummaryDTO

    var body: some View {
        ZStack {
            Color.black
            LuneArtworkImage(
                path: nextEpisode.backdropURL ?? nextEpisode.posterURL,
                contentMode: .fill,
                alignment: .top,
                fallbackMarkSize: 96
            )
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black.opacity(0.8), location: 0.35),
                    .init(color: .clear, location: 0.75),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black.opacity(0.3), location: 0.35),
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

/// Where the shrunk picture goes: a 560 pt wide card at the top-left corner of the safe area.
enum UpNextPictureLayout {
    static let origin = CGPoint(x: 80, y: 60)
    static let width: CGFloat = 560
    static let cornerRadius: CGFloat = LuneRadius.md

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

    @State private var containerSize: CGSize = .zero

    func body(content: Content) -> some View {
        let rect = UpNextPictureLayout.videoRect(in: containerSize, videoSize: videoSize)
        let scale = isActive && rect.width > 0 ? UpNextPictureLayout.width / rect.width : 1
        let offset = isActive
            ? CGSize(
                width: UpNextPictureLayout.origin.x - rect.minX * scale,
                height: UpNextPictureLayout.origin.y - rect.minY * scale
            )
            : .zero

        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { containerSize = $0 }
            .mask {
                // In unscaled coordinates, so the corner radius is divided by the scale.
                Color.clear
                    .overlay(alignment: .topLeading) {
                        RoundedRectangle(
                            cornerRadius: isActive ? UpNextPictureLayout.cornerRadius / scale : 0,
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
    /// (1760 × 960 pt), so its mask would trim the full-screen picture and the card would be
    /// placed and cropped in the wrong coordinates.
    func upNextPicture(isActive: Bool, videoSize: CGSize?) -> some View {
        modifier(UpNextPictureModifier(isActive: isActive, videoSize: videoSize))
    }
}

/// The next episode's details and the two buttons, bottom-left over `UpNextBackdrop`.
///
/// The host owns `focus` and moves it to `.playNow` when the screen appears, so the remote lands
/// on Play next. Menu while it is focused does the same as the second button: during the
/// credits it puts the episode back full screen (keep watching); after the end it closes.
struct UpNextOverlayView: View {
    enum Focus: Hashable {
        case playNow
        case cancel
    }

    let nextEpisode: MediaItemSummaryDTO
    let phase: UpNextPhase
    /// Seconds left before the next episode starts, or nil when nothing is counting down.
    let countdownSeconds: Int?
    /// What the countdown started from, so the Play next fill can sweep across.
    let countdownTotal: Int
    let focus: FocusState<Focus?>.Binding
    let onPlayNow: () -> Void
    /// Watch credits (credits phase) or Cancel (after the end of the file).
    let onDismiss: () -> Void

    private var eyebrowLabel: String {
        if let code = DetailFormatting.episodeCode(
            season: nextEpisode.seasonNumber,
            episode: nextEpisode.episodeNumber,
            absolute: nextEpisode.absoluteEpisodeNumber
        ) {
            return "UP NEXT · \(code)"
        }
        return "UP NEXT"
    }

    private var metadataLabel: String? {
        let parts = [
            nextEpisode.seriesTitle.flatMap { $0.isEmpty ? nil : $0 },
            DetailFormatting.durationLabel(ms: nextEpisode.durationMS),
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var playTitle: String {
        countdownSeconds.map { "Play next in \($0)" } ?? "Play next"
    }

    private var countdownProgress: Double {
        guard let countdownSeconds, countdownTotal > 0 else { return 0 }
        return min(1, max(0, Double(countdownTotal - countdownSeconds) / Double(countdownTotal)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 16) {
                Text(eyebrowLabel)
                    .font(LuneFont.pill)
                    .tracking(1.0)
                    .foregroundStyle(LuneColor.accent.opacity(0.7))
                    .luneTabular()

                Text(nextEpisode.title)
                    .font(LuneFont.heroTitle)
                    .tracking(LuneFont.Tracking.heroTitle)
                    .foregroundStyle(LuneColor.accent)
                    .lineLimit(2)

                if let metadataLabel {
                    Text(metadataLabel)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.accent.opacity(0.7))
                        .luneTabular()
                        .lineLimit(1)
                }

                if let overview = nextEpisode.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 25, weight: .regular))
                        .foregroundStyle(LuneColor.accent.opacity(0.8))
                        .lineLimit(3)
                        .lineSpacing(4)
                }

                HStack(spacing: 20) {
                    Button(action: onPlayNow) {
                        UpNextPlayLabel(title: playTitle, progress: countdownProgress)
                    }
                    .buttonStyle(LuneNoPlatterButtonStyle())
                    .focused(focus, equals: .playNow)

                    LuneSecondaryGlassButton(
                        phase == .credits ? "Watch credits" : "Cancel",
                        minHeight: 66,
                        action: onDismiss
                    )
                    .focused(focus, equals: .cancel)
                }
                .padding(.top, 12)
                .onExitCommand(perform: onDismiss)
            }
            .frame(maxWidth: 900, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.leading, 80)
        .padding(.bottom, 100)
        .ignoresSafeArea()
        .transition(.opacity)
    }
}

/// "Play next in N": white when focused, with a darker fill sweeping left to right as it counts.
private struct UpNextPlayLabel: View {
    let title: String
    let progress: Double

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Label(title, systemImage: "play.fill")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(isFocused ? LuneColor.onAccent : LuneColor.accent)
            .luneTabular()
            .padding(.horizontal, 34)
            .frame(minHeight: 66)
            .background(
                Capsule().fill(isFocused ? Color.white : Color.white.opacity(0.16))
            )
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(isFocused ? Color.black.opacity(0.12) : Color.white.opacity(0.14))
                        .frame(width: proxy.size.width * progress)
                        .animation(.linear(duration: 0.95), value: progress)
                }
                .clipShape(Capsule())
                .allowsHitTesting(false)
            }
            .scaleEffect(isFocused ? 1.05 : 1.0)
            .animation(.easeOut(duration: 0.16), value: isFocused)
    }
}
