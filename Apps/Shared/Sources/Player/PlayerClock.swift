import Observation
import SwiftUI

/// The engine's playhead, which moves about ten times a second.
///
/// Reading it while drawing redraws the reader each time, so the player screen itself never does:
/// what shows the time sits in a `PlayerClockReader`, and what acts on it in a `PlayerClockWatcher`.
/// Event handlers and tasks may read it freely.
@MainActor
@Observable
final class PlayerClock {
    private(set) var time: Double = 0
    /// The playhead on the source's own timeline, which subtitles are timed to.
    private(set) var sourceTime: Double = 0
    private(set) var bufferedTime: Double = 0

    func setTime(_ value: Double) {
        if value != time { time = value }
    }

    func setSourceTime(_ value: Double) {
        if value != sourceTime { sourceTime = value }
    }

    func setBufferedTime(_ value: Double) {
        if value != bufferedTime { bufferedTime = value }
    }
}

/// The part of the player that shows the time, redrawn on its own as the clock moves.
struct PlayerClockReader<Content: View>: View {
    let clock: PlayerClock
    @ViewBuilder let content: (PlayerClock) -> Content

    var body: some View { content(clock) }
}

/// Calls `onChange` when something worked out from the clock changes, without redrawing the player.
struct PlayerClockWatcher<Value: Equatable>: View {
    let clock: PlayerClock
    var initial = false
    let value: (PlayerClock) -> Value
    let onChange: (Value) -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: value(clock), initial: initial) { _, new in onChange(new) }
    }
}
