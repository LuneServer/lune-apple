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
// The first two are shared with iOS (`Apps/Shared/Sources/Player/UpNextPicture.swift`).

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

    /// Sentence-case context line above the title (never an uppercase kicker).
    private var contextLabel: String {
        if let code = DetailFormatting.episodeCode(
            season: nextEpisode.seasonNumber,
            episode: nextEpisode.episodeNumber,
            absolute: nextEpisode.absoluteEpisodeNumber
        ) {
            return "Up next · \(code)"
        }
        return "Up next"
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
                Text(contextLabel)
                    .font(LuneFont.meta)
                    .foregroundStyle(LuneColor.accent.opacity(0.8))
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
                        .fill(isFocused ? LuneColor.onAccent.opacity(0.12) : Color.white.opacity(0.14))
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
