import SwiftUI
import LuneKit
import LuneUI

// Touch player pieces shared by the AetherEngine player (`LunePlayerView`) and the Apple Native
// Player (`NativePlayerView`), so both look and behave the same.

// MARK: - Skip Pill

/// "Skip intro" / "Skipping Intro in 3" over the bottom-trailing corner, with Keep Watching while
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
                        Button("Keep watching", action: onKeepWatching)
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

// MARK: - Up Next

/// Up Next over `UpNextBackdrop`, while the host's picture plays on in the corner
/// (`.upNextPicture`): the next episode's details bottom-left, Play Next with its countdown
/// sweeping across, and Watch Credits (credits) or Cancel (after the end). Runs the countdown
/// itself and calls `onPlayNext` when it reaches zero.
struct PlayerUpNextOverlay: View {
    let next: MediaItemSummaryDTO
    let phase: UpNextPhase
    @Binding var countdown: Int?
    /// Read on every tick: once the user dismisses Up Next the countdown stops.
    let isDismissed: () -> Bool
    /// Shown instead of `countdown` when set: a credits auto-skip countdown replaces Up Next's.
    var displayedSeconds: Int?
    /// What the shown countdown started from, so the Play Next fill can sweep across.
    var countdownTotal: Int?
    let onPlayNext: () -> Void
    let onDismiss: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isRegular: Bool { sizeClass == .regular && verticalSizeClass == .regular }

    private var shownSeconds: Int? { displayedSeconds ?? countdown }

    /// Sentence-case context line above the title (never an uppercase kicker).
    private var contextLabel: String {
        if let code = DetailFormatting.episodeCode(
            season: next.seasonNumber,
            episode: next.episodeNumber,
            absolute: next.absoluteEpisodeNumber
        ) {
            return "Up next · \(code)"
        }
        return "Up next"
    }

    private var metadata: String? {
        let parts = [
            next.seriesTitle.flatMap { $0.isEmpty ? nil : $0 },
            DetailFormatting.durationLabel(ms: next.durationMS),
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var progress: Double {
        let total = countdownTotal ?? phase.countdownSeconds
        guard let shownSeconds, total > 0 else { return 0 }
        return min(1, max(0, Double(total - shownSeconds) / Double(total)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isRegular ? 10 : 6) {
            Spacer(minLength: 0)

            Text(contextLabel)
                .font(LuneFont.meta)
                .foregroundStyle(.white.opacity(0.8))
                .luneTabular()

            Text(next.title)
                .font(isRegular ? .largeTitle.weight(.bold) : .title2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)

            if let metadata {
                Text(metadata)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .luneTabular()
                    .lineLimit(1)
            }

            // Compact height (iPhone landscape) has no room for the overview under the picture.
            if verticalSizeClass == .regular, let overview = next.overview, !overview.isEmpty {
                Text(overview)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(3)
            }

            HStack(spacing: 12) {
                Button(action: onPlayNext) {
                    UpNextPlayNextLabel(
                        title: shownSeconds.map { "Play next in \($0)" } ?? "Play next",
                        progress: progress
                    )
                }
                .buttonStyle(.plain)

                Button(phase == .credits ? "Watch credits" : "Cancel", action: onDismiss)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.glass)
                    .controlSize(.large)
            }
            .padding(.top, isRegular ? 10 : 6)
        }
        .frame(maxWidth: isRegular ? 620 : 460, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.horizontal, isRegular ? 32 : 20)
        .padding(.bottom, isRegular ? 32 : 16)
        .transition(.opacity)
        .task(id: "\(next.id)-\(phase)") {
            countdown = UpNextTiming.startingCountdown(for: phase, current: countdown)
            while let remaining = countdown, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled || isDismissed() { return }
                countdown = remaining - 1
            }
            if !Task.isCancelled && !isDismissed() {
                // Not awaited by the host: loading the next episode removes this overlay and
                // cancels its task, and a cancelled task would abort the next episode's request.
                onPlayNext()
            }
        }
    }
}

/// "Play Next in N": a white capsule with a darker fill sweeping left to right as it counts.
private struct UpNextPlayNextLabel: View {
    let title: String
    let progress: Double

    var body: some View {
        Label(title, systemImage: "play.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(LuneColor.onAccent)
            .luneTabular()
            .padding(.horizontal, 22)
            .frame(minHeight: 48)
            .background(Capsule().fill(.white))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(LuneColor.onAccent.opacity(0.12))
                        .frame(width: proxy.size.width * progress)
                        .animation(.linear(duration: 0.95), value: progress)
                }
                .clipShape(Capsule())
                .allowsHitTesting(false)
            }
            .contentShape(Capsule())
    }
}

// MARK: - Error Card

/// "Couldn’t play this" (with Retry) / "Playback stopped" over the player.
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
                    Button("Try again", action: onRetry)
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
            Menu("Color") {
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
            Label("Subtitle style", systemImage: "textformat.size")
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
