import Foundation
import LuneKit

/// What a load of the player starts with, kept so that Retry starts the same way.
struct PlayerStart {
    let itemID: String
    /// nil resumes where the server says, 0 starts over.
    var positionMS: Int64?
    var audioStreamIndex: Int?
    var subtitle: AetherSubtitleStart
}

/// Keeps one player screen's loads apart. Loading takes several round trips, and by the time it is
/// ready the screen may have closed or moved to another title: only the newest load of an open
/// screen may start playing, or its sound would come from nowhere.
@MainActor
final class PlayerLoads {
    private(set) var start: PlayerStart?
    private(set) var isClosed = false
    /// The title the engine last really started. Until it matches, the clock still shows the one before.
    private var loadedItemID: String?
    private var opened: (itemID: String, wasWatched: Bool)?
    private var token = 0

    /// Starts a load and makes any earlier one stale. nil once the screen has closed.
    func begin(_ start: PlayerStart) -> Int? {
        guard !isClosed else { return nil }
        token += 1
        self.start = start
        AetherEngineHolder.shared.owner = self
        return token
    }

    func isCurrent(_ token: Int) -> Bool { !isClosed && token == self.token }

    var current: Int { token }

    /// The engine is about to take the new stream: its clock starts over.
    func willLoad() { loadedItemID = nil }

    func didLoad(_ itemID: String) { loadedItemID = itemID }

    /// Whether the engine's clock belongs to `itemID`.
    func hasLoaded(_ itemID: String) -> Bool { loadedItemID == itemID }

    /// Whether the shared engine is still this screen's to stop.
    var ownsEngine: Bool { AetherEngineHolder.shared.owner === self }

    /// The viewer picked a track: Retry keeps it.
    func pickAudio(_ index: Int) { start?.audioStreamIndex = index }
    func pickSubtitle(_ subtitle: AetherSubtitleStart) { start?.subtitle = subtitle }

    /// The title's details have loaded. Only the first answer counts: playing a watched title again
    /// clears its mark on the server, so a later load (another quality, Retry) can't tell any more.
    func noteOpened(_ itemID: String, alreadyWatched: Bool) {
        if opened?.itemID != itemID { opened = (itemID, alreadyWatched) }
    }

    /// Whether `itemID` was already watched when it was opened. nil when its details never loaded.
    func wasWatched(_ itemID: String) -> Bool? {
        opened?.itemID == itemID ? opened?.wasWatched : nil
    }

    /// True the first time only.
    func close() -> Bool {
        defer { isClosed = true }
        return !isClosed
    }

    func reopen() { isClosed = false }

    /// How a change of quality should start `itemID`: from where it is, with the tracks in use, or
    /// while it is still loading, the way that load was going to.
    func reload(_ itemID: String, positionSeconds: Double, audioStreamIndex: Int?, subtitle: AetherSubtitleStart) -> PlayerStart {
        // A converted stream takes a while to show its first picture; until then the clock says 0.
        guard hasLoaded(itemID), positionSeconds > 1 else { return retry(itemID, positionSeconds: 0) }
        return PlayerStart(
            itemID: itemID,
            positionMS: Int64(max(0, positionSeconds) * 1000),
            audioStreamIndex: audioStreamIndex,
            subtitle: subtitle
        )
    }

    /// How Retry should start `itemID`: from where it had got to, else as it was first asked for.
    func retry(_ itemID: String, positionSeconds: Double) -> PlayerStart {
        var start = start?.itemID == itemID ? start! : PlayerStart(itemID: itemID, positionMS: 0, subtitle: .serverDefault)
        if hasLoaded(itemID), positionSeconds > 1 { start.positionMS = Int64(positionSeconds * 1000) }
        return start
    }
}
