import SwiftUI
import LuneKit
import LuneUI

// The pause synopsis, shared by the Apple TV (`AetherPlayerView`) and iPhone / iPad
// (`LunePlayerView`) Aether players, like lune-web's `TheaterPlayer` pause stage: when playback is
// paused and the controls have sat idle for `idleDelay`, the controls fade out and the title, a
// "Paused · …" meta line and a 3-line synopsis settle in at the lower left over a Scrim Ink fade.
// Any press, click, tap or swipe brings the controls back, and that input does nothing else.
//
// Each host owns the timing: it arms an idle task keyed by `PlayerPauseSynopsis.IdleKey`
// (re-created on every interaction), and on firing hides its HUD and shows this view.

/// What the pause synopsis says about the item on screen.
struct PlayerPauseSynopsis: Equatable {
    /// How long the paused controls must sit untouched before they give way to the synopsis.
    static let idleDelay: Duration = .seconds(4)

    /// The meta line's lead (`LuneMetaLine` reason).
    static let reason = "Paused"

    let title: String
    /// `Series · S01E03` (or the year for a film), then the time left.
    let metaParts: [String]
    let overview: String?

    /// nil until the item's details have loaded: there is nothing to say without them.
    init?(detail: MediaItemDetailDTO?, fallbackTitle: String?, positionSeconds: Double, durationSeconds: Double) {
        guard let detail else { return nil }
        let title = detail.title.isEmpty ? (fallbackTitle ?? "") : detail.title
        guard !title.isEmpty else { return nil }
        self.title = title

        var parts: [String] = []
        if detail.kind == "episode" {
            // Same "Series · S01E03" line as the transport HUD, so the paused screen reads alike.
            if let series = detail.seriesTitle, !series.isEmpty { parts.append(series) }
            if let code = DetailFormatting.episodeCode(
                season: detail.seasonNumber,
                episode: detail.episodeNumber,
                absolute: detail.absoluteEpisodeNumber
            ) {
                parts.append(code)
            }
        } else if let year = detail.year, year > 0 {
            parts.append(String(year))
        }
        let remainingMS = Int64(max(0, durationSeconds - positionSeconds) * 1000.0)
        if remainingMS >= 60_000, let left = DetailFormatting.durationLabel(ms: remainingMS) {
            parts.append("\(left) left")
        }
        self.metaParts = parts

        let overview = detail.overview?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.overview = (overview?.isEmpty ?? true) ? nil : overview
    }

    /// Identity of a host's idle countdown. The host bumps `generation` on every interaction, so
    /// the countdown restarts; it only runs while `isArmed`.
    struct IdleKey: Hashable {
        var isArmed: Bool
        var generation: Int
    }
}

/// The paused screen: a Scrim Ink fade and the title, meta line and synopsis settling in at the
/// lower left. The host inserts it with an opacity transition; the copy then settles (just fades
/// in under Reduce Motion). On iOS any tap or drag on it calls `onDismiss`; on tvOS the host's
/// remote handlers do that, so the view takes no input.
struct PlayerPauseSynopsisView: View {
    let synopsis: PlayerPauseSynopsis
    var onDismiss: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var isSettled = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PlayerScrim.pauseFade
                .ignoresSafeArea()

            copy
                .frame(maxWidth: Metrics.copyWidth(isRegular: isRegular), alignment: .leading)
                .padding(.leading, Metrics.leading(isRegular: isRegular))
                .padding(.trailing, Metrics.leading(isRegular: isRegular))
                .padding(.bottom, Metrics.bottom(isRegular: isRegular))
                .opacity(isSettled ? 1 : 0)
                .offset(y: isSettled || reduceMotion ? 0 : Metrics.settleDistance)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        // Copy on the picture is cinema-dark whatever the app's appearance.
        .environment(\.colorScheme, .dark)
        .onAppear {
            // The fade arrives with the host's transition; the copy settles just after it.
            withAnimation(reduceMotion ? LuneMotion.reducedDissolve : LuneMotion.settle.delay(0.12)) {
                isSettled = true
            }
        }
        #if os(iOS)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in onDismiss() })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the playback controls")
        .accessibilityAction { onDismiss() }
        #else
        .allowsHitTesting(false)
        #endif
    }

    private var isRegular: Bool {
        #if os(tvOS)
        return true
        #else
        return horizontalSizeClass == .regular && verticalSizeClass == .regular
        #endif
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: Metrics.spacing) {
            Text(synopsis.title)
                .font(LuneFont.overlayTitle)
                .tracking(LuneFont.Tracking.overlayTitle)
                .foregroundStyle(LuneColor.ink)
                .lineLimit(2)
                // Descender room for the last line of a two-line title.
                .padding(.bottom, 2)

            LuneMetaLine(reason: PlayerPauseSynopsis.reason, synopsis.metaParts)

            if let overview = synopsis.overview {
                Text(overview)
                    .font(Metrics.overviewFont(isRegular: isRegular))
                    .foregroundStyle(LuneColor.ink.opacity(0.82))
                    .lineSpacing(Metrics.overviewLineSpacing)
                    .lineLimit(3)
                    .padding(.top, Metrics.overviewGap)
            }
        }
    }

    private enum Metrics {
        #if os(tvOS)
        static let spacing: CGFloat = 10
        static let overviewGap: CGFloat = 6
        static let overviewLineSpacing: CGFloat = 4
        static let settleDistance: CGFloat = 18
        static func copyWidth(isRegular: Bool) -> CGFloat { 900 }
        static func leading(isRegular: Bool) -> CGFloat { 80 }
        /// Where the transport title sits, and above two lines of bottom subtitles.
        static func bottom(isRegular: Bool) -> CGFloat { 200 }
        static func overviewFont(isRegular: Bool) -> Font { LuneFont.body }
        #else
        static let spacing: CGFloat = 6
        static let overviewGap: CGFloat = 4
        static let overviewLineSpacing: CGFloat = 2
        static let settleDistance: CGFloat = 10
        static func copyWidth(isRegular: Bool) -> CGFloat { isRegular ? 560 : 420 }
        static func leading(isRegular: Bool) -> CGFloat { isRegular ? 32 : 20 }
        static func bottom(isRegular: Bool) -> CGFloat { isRegular ? 120 : 64 }
        static func overviewFont(isRegular: Bool) -> Font { isRegular ? .body : .subheadline }
        #endif
    }
}

// MARK: - Scrims

/// The players' Scrim Ink (`LuneColor.scrimInk`) fades: eased stops instead of a two-stop linear
/// ramp, so the darkening has no visible edge over bright frames.
enum PlayerScrim {
    /// Eased stops from clear to `opacity` Scrim Ink (smoothstep), for a gradient that runs from
    /// its clear end to its dark end.
    static func easedStops(to opacity: Double, steps: Int = 8) -> [Gradient.Stop] {
        (0...steps).map { index in
            let t = Double(index) / Double(steps)
            let eased = t * t * (3 - 2 * t)
            return Gradient.Stop(color: LuneColor.scrimInk.opacity(opacity * eased), location: t)
        }
    }

    /// A fade from clear at `start` to `opacity` Scrim Ink at `end`.
    static func fade(to opacity: Double, from start: UnitPoint, to end: UnitPoint) -> LinearGradient {
        LinearGradient(stops: easedStops(to: opacity), startPoint: start, endPoint: end)
    }

    /// Behind the pause synopsis: a left-hand fade (like lune-web's pause stage) over a lower one.
    static var pauseFade: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: LuneColor.scrimInk.opacity(0.78), location: 0),
                    .init(color: LuneColor.scrimInk.opacity(0.36), location: 0.38),
                    .init(color: LuneColor.scrimInk.opacity(0.10), location: 0.56),
                    .init(color: .clear, location: 0.7),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            fade(to: 0.7, from: UnitPoint(x: 0.5, y: 0.35), to: .bottom)
        }
        .allowsHitTesting(false)
    }
}
