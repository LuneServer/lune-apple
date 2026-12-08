import SwiftUI
import LuneKit
import LuneUI

// Touch player pieces shared by the AetherEngine player (`LunePlayerView`) and the Apple Native
// Player (`NativePlayerView`), so both look and behave the same.

// MARK: - Skip Pill

/// "Skip Intro" / "Skipping Intro in 3" over the bottom-trailing corner, with Keep Watching while
/// an automatic skip counts down.
struct PlayerSkipPill: View {
    let label: String
    let isCountingDown: Bool
    let bottomPadding: CGFloat
    let onSkip: () -> Void
    let onKeepWatching: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Button(action: onSkip) {
                        Label(label, systemImage: "forward.end.fill")
                            .luneTabular()
                    }
                    .buttonStyle(LunePrimaryCTAStyle())

                    if isCountingDown {
                        Button("Keep Watching", action: onKeepWatching)
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.glass)
                    }
                }
            }
            .padding(.horizontal, sizeClass == .regular ? 32 : 24)
            .padding(.bottom, bottomPadding)
        }
        .transition(.opacity)
    }
}

// MARK: - Up Next Card

/// The corner card over the closing credits (or the last frame): the next episode, Play Next
/// with its countdown, and Watch Credits / Close. Runs the countdown itself and calls
/// `onPlayNext` when it reaches zero.
struct PlayerUpNextCard: View {
    let next: MediaItemSummaryDTO
    let phase: UpNextPhase
    @Binding var countdown: Int?
    /// Read on every tick: once the user dismisses Up Next the countdown stops.
    let isDismissed: () -> Bool
    /// Shown instead of `countdown` when set: a credits auto-skip countdown replaces Up Next's.
    var displayedSeconds: Int?
    var bottomPadding: CGFloat = 24
    let onPlayNext: () -> Void
    let onDismiss: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                card
            }
            .padding(.horizontal, sizeClass == .regular ? 32 : 24)
            .padding(.bottom, bottomPadding)
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
        .task(id: "\(next.id)-\(phase)") {
            countdown = UpNextTiming.startingCountdown(for: phase, current: countdown)
            while let remaining = countdown, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled || isDismissed() { return }
                countdown = remaining - 1
            }
            if !Task.isCancelled && !isDismissed() {
                // Not awaited by the host: loading the next episode removes this card and cancels
                // its task, and a cancelled task would abort the next episode's request.
                onPlayNext()
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                LuneArtworkImage(
                    path: next.backdropURL ?? next.posterURL,
                    alignment: .center,
                    fallbackMonogram: next.title,
                    fallbackMarkSize: 24,
                    knownSize: CGSize(width: 128, height: 72)
                )
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("UP NEXT")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.7))
                    if let code = DetailFormatting.episodeCode(
                        season: next.seasonNumber,
                        episode: next.episodeNumber,
                        absolute: next.absoluteEpisodeNumber
                    ), next.title.uppercased() != code {
                        Text(code)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .luneTabular()
                    }
                    Text(next.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }
            }

            HStack(spacing: 10) {
                Button(action: onPlayNext) {
                    Text((displayedSeconds ?? countdown).map { "Play Next in \($0)" } ?? "Play Next")
                        .luneTabular()
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(LunePrimaryCTAStyle())

                Button(phase == .ended ? "Close" : "Watch Credits", action: onDismiss)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.glass)
            }
        }
        .padding(16)
        .frame(width: 340)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous))
    }
}

// MARK: - Error Card

/// "Playback Error" (with Retry) / "Playback Stopped" over the player.
struct PlayerErrorCard: View {
    let title: String
    let message: String
    var onRetry: (() -> Void)?
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(LuneColor.warning)
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                if let onRetry {
                    Button("Retry", action: onRetry)
                        .buttonStyle(LunePrimaryCTAStyle())
                }
                Button("Close", action: onClose)
                    .font(.headline)
                    .buttonStyle(.glass)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: 420)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: LuneRadius.lg, style: .continuous))
        .padding(24)
    }
}

// MARK: - Menus

/// A menu row with a checkmark when selected.
struct PlayerCheckButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isOn {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

/// Streaming quality presets (the same list as Settings ▸ Streaming Quality).
enum PlayerQualityPreset {
    static let all: [(title: String, bitrate: Int64?)] = [
        ("Auto", nil),
        ("4K · 20 Mbps", 20_000_000),
        ("1080p · 10 Mbps", 10_000_000),
        ("720p · 4 Mbps", 4_000_000),
        ("480p · 2 Mbps", 2_000_000),
    ]
}

/// Size / Colour / Background / Outline, applied at once and saved to the synced preferences.
struct PlayerSubtitleStyleMenu: View {
    let current: SubtitleStyle
    let onSelect: (SubtitleStyle) -> Void

    var body: some View {
        Menu {
            Menu("Size") {
                ForEach(SubtitleStyle.Size.allCases, id: \.self) { size in
                    PlayerCheckButton(title: size.displayName, isOn: current.size == size) {
                        var next = current
                        next.size = size
                        onSelect(next)
                    }
                }
            }
            Menu("Colour") {
                ForEach(SubtitleStyle.Color.allCases, id: \.self) { color in
                    PlayerCheckButton(title: color.displayName, isOn: current.color == color) {
                        var next = current
                        next.color = color
                        onSelect(next)
                    }
                }
            }
            PlayerCheckButton(title: "Background", isOn: current.background) {
                var next = current
                next.background.toggle()
                onSelect(next)
            }
            PlayerCheckButton(title: "Outline", isOn: current.outline) {
                var next = current
                next.outline.toggle()
                onSelect(next)
            }
        } label: {
            Label("Subtitle Style", systemImage: "textformat.size")
        }
    }
}

/// Circular glass icon used for the HUD's top-bar buttons and menus.
struct PlayerHUDIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.body.weight(.semibold))
            .frame(width: 22, height: 22)
            .padding(4)
    }
}

extension View {
    /// Goes on a `Menu`'s content, which SwiftUI shows only while the menu is open: reports open
    /// (true) and closed (false) so the player can hold its controls. Auto-hiding them under an open
    /// menu removes the menu's button and closes the menu with it.
    func onPlayerMenuPresence(_ action: @escaping (Bool) -> Void) -> some View {
        onAppear { action(true) }
            .onDisappear { action(false) }
    }
}
