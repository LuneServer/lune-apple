import AetherEngine
import Foundation
import LuneKit
import Observation

/// Steers `AetherEngine` onto a Watch Together room's shared timeline and reports whether it's
/// ready, like lune-web's `TheaterPlayer` sync loop (same parameters; see `TogetherSyncState`).
///
/// - Ticks every 200 ms, at once when `room.seq` changes, and exactly on a future anchor, so
///   every member starts on the same moment rather than up to a tick late.
/// - Large drift seeks (> 2 s playing, > 40 ms paused); small drift nudges the rate
///   (pitch-preserving: AetherEngine pins `AVAudioTimePitchAlgorithm.timeDomain` on both paths).
/// - Local pause / seek apply at once, then hold corrections until the room reflects them.
///
/// The engine's clock publishes at ~10 Hz, so the playhead is extrapolated (`PlayheadEstimator`).
@Observable
@MainActor
final class AetherTogetherSync {
    static let tickInterval: Duration = .milliseconds(200)
    static let seekSendDebounce: Duration = .milliseconds(250)

    /// The membership being followed (nil outside a room).
    private(set) var session: WatchTogetherSession?
    /// A short-lived toast ("Sam paused", "Only the host can control playback").
    private(set) var notice: String?
    /// Whole seconds left on a synchronized start, nil when none is pending.
    private(set) var countdownSeconds: Int?

    @ObservationIgnored weak var engine: AetherEngine?
    /// The item the player has loaded (or is loading).
    @ObservationIgnored var localItemID: String?
    /// A playback plan is attached (negotiation finished).
    @ObservationIgnored var hasPlan = false
    /// Non-zero when the current stream is a pre-seeked EVENT/unknown-duration HLS fallback.
    @ObservationIgnored var streamOffsetSeconds: Double = 0
    @ObservationIgnored var isUserScrubbing: @MainActor () -> Bool = { false }
    /// Switches the player to the room's item, starting at the given position (ms).
    @ObservationIgnored var onFollowItem: @MainActor (_ itemID: String, _ startPositionMS: Int64) -> Void = { _, _ in }

    /// How far the film was really watched, in seconds. The clock can't say once it has ended: a file
    /// that is shorter than it states jumps to the stated length.
    @ObservationIgnored var playedTo: @MainActor () -> Double = { 0 }
    /// Opens the film that has ended again, at the given position (ms), because the room went back.
    @ObservationIgnored var onReplay: @MainActor (_ positionMS: Int64) -> Void = { _ in }
    /// `onReplay` or a stream reload is in flight and the engine hasn't attached the new stream yet.
    @ObservationIgnored private var isReloading = false

    @ObservationIgnored private var engineState: PlaybackState = .idle
    @ObservationIgnored private var isBuffering = false
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var estimator = PlayheadEstimator()
    @ObservationIgnored private var syncState = TogetherSyncState()
    @ObservationIgnored private var appliedRate: Double = 1
    @ObservationIgnored private var seekInFlight = false
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var anchorTask: Task<Void, Never>?
    @ObservationIgnored private var scheduledAnchor: Int64 = -1
    @ObservationIgnored private var seekSendTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var seenSeq: UInt64?
    @ObservationIgnored private var seenActionAt: Date?
    @ObservationIgnored private var followRequestedItemID: String?
    @ObservationIgnored private var playbackFailed = false
    /// Members whose video stopped working, already announced for `toldFailedItemID`.
    @ObservationIgnored private var toldFailedIDs: Set<String> = []
    @ObservationIgnored private var toldFailedItemID: String?

    var isActive: Bool { session != nil }

    // MARK: - Membership

    /// Starts (or stops, with nil) following a room.
    func bind(_ next: WatchTogetherSession?) {
        guard next !== session else { return }
        loopTask?.cancel()
        loopTask = nil
        anchorTask?.cancel()
        anchorTask = nil
        seekSendTask?.cancel()
        seekSendTask = nil
        scheduledAnchor = -1
        followRequestedItemID = nil
        isReloading = false
        syncState = TogetherSyncState()
        countdownSeconds = nil
        session = next
        seenSeq = next?.room.seq
        seenActionAt = next?.room.lastAction?.at
        guard let next else {
            resetRate()
            return
        }
        next.report(playbackFailed: playbackFailed)
        tick()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tickInterval)
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    /// The membership ended from the server's side (room ended, removed).
    func handleClosed(_ reason: TogetherCloseReason) {
        bind(nil)
        if let notice = TogetherText.closedNotice(for: reason) {
            showNotice(notice, seconds: 5)
        }
    }

    // MARK: - Engine observation (fed by the player's `.onReceive` handlers)

    func noteEngineState(_ state: PlaybackState) {
        engineState = state
        updateAdvancing()
    }

    func noteBuffering(_ buffering: Bool) {
        isBuffering = buffering
        updateAdvancing()
    }

    func noteSeeking(_ seeking: Bool) {
        isSeeking = seeking
    }

    /// This player has given up on the title (or is trying again): the room stops waiting for it.
    func notePlaybackFailed(_ failed: Bool) {
        playbackFailed = failed
        if failed { isReloading = false }
        session?.report(playbackFailed: failed)
    }

    func noteClock(_ seconds: Double) {
        estimator.sample(seconds, at: Self.now())
    }

    /// The precise local playhead (seconds), between the clock's ~10 Hz updates.
    func preciseTime() -> Double {
        estimator.position(at: Self.now())
    }

    /// A new item is loading: forget its playhead and the synced epoch.
    func noteItemLoading(_ itemID: String) {
        localItemID = itemID
        syncState.resetEpoch()
        if followRequestedItemID == itemID { followRequestedItemID = nil }
    }

    /// A replacement stream (replay, quality switch, or out-of-window EVENT seek) is negotiating.
    func noteStreamReloading() {
        isReloading = true
    }

    /// The newly loaded stream is now attached to the engine.
    func noteStreamLoaded() {
        isReloading = false
    }

    private func updateAdvancing() {
        estimator.setAdvancing(engineState == .playing && !isBuffering, at: Self.now())
    }

    // MARK: - Room updates

    /// Call whenever the room snapshot changes: reacts to play/pause/seek at once rather than on
    /// the next tick, and toasts other members' actions.
    func roomDidChange() {
        guard let session else { return }
        let room = session.room
        if room.seq != seenSeq {
            seenSeq = room.seq
            tick()
        }
        announceFailedMembers(in: room, memberID: session.memberID)
        if let action = room.lastAction, action.at != seenActionAt {
            seenActionAt = action.at
            guard action.memberID != session.memberID else { return }
            let name = action.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "Someone"
            switch action.kind {
            case .play: showNotice("\(name) pressed play")
            case .pause: showNotice("\(name) paused")
            case .seek: showNotice("\(name) jumped to \(DetailFormatting.timecode(ms: action.positionMS))")
            case .setItem: showNotice("\(name) changed what’s playing")
            case .start: showNotice("\(name) started playback")
            case .ready, .unready, .stall, .resume, .unknown: break
            }
        }
    }

    /// Says once per title when the video stops working for someone else. The lobby and the panel
    /// show it beside their name.
    private func announceFailedMembers(in room: TogetherRoom, memberID: String) {
        if toldFailedItemID != room.itemID {
            toldFailedItemID = room.itemID
            toldFailedIDs = []
        }
        let news = room.members.filter {
            $0.playbackFailed && $0.status != .away && $0.id != memberID && !toldFailedIDs.contains($0.id)
        }
        guard !news.isEmpty else { return }
        toldFailedIDs.formUnion(news.map(\.id))
        guard room.state != .lobby else { return }
        showNotice("The video won’t play for \(TogetherText.names(news.map(\.displayName)))", seconds: 6)
    }

    // MARK: - Sync loop

    func tick() {
        guard let session, !session.isClosed, let engine else { return }
        let room = session.room
        let serverNow = session.serverNowMS()
        let now = Self.now()
        scheduleAnchorTick(room: room, serverNow: serverNow)

        let loaded: Bool = {
            guard !isReloading else { return false }
            switch engineState {
            case .playing, .paused, .seeking, .ended: return hasPlan
            default: return false
            }
        }()
        let snapshot = TogetherPlayerSnapshot(
            itemID: localItemID,
            isLoaded: loaded,
            positionSeconds: engineState == .ended ? playedTo() : estimator.position(at: now),
            isPlaying: engineState == .playing,
            isSeeking: isSeeking || engineState == .seeking,
            isBuffering: isBuffering,
            hasEnded: engineState == .ended,
            rate: appliedRate
        )
        let decision = syncState.tick(
            room: room,
            serverNowMS: serverNow,
            canWatch: session.canWatch,
            player: snapshot,
            isUserScrubbing: isUserScrubbing(),
            seekInFlight: seekInFlight,
            now: now
        )

        switch decision.transport {
        case .none: break
        case .play: engine.play()
        case .pause: engine.pause()
        case .seek(let seconds): performSeek(to: seconds, engine: engine)
        case .replay(let seconds):
            // One that broke off stays on its card, where Try again picks up at the room's position.
            if !playbackFailed {
                isReloading = true
                onReplay(Int64(seconds * 1000))
            }
        }
        if let rate = decision.rate { applyRate(rate, engine: engine) }

        let countdown = decision.isCountingDown
            ? TogetherTimeline.countdownSeconds(room: room, serverNowMS: serverNow)
            : nil
        if countdown != countdownSeconds { countdownSeconds = countdown }

        // Follow the room to its item (someone changed episode, or we joined mid-switch).
        if room.itemID != localItemID, session.canWatch, followRequestedItemID != room.itemID {
            followRequestedItemID = room.itemID
            syncState.resetEpoch()
            onFollowItem(room.itemID, Int64(session.expectedPositionMS()))
        }

        session.report(status: decision.status, positionMS: decision.positionMS, epoch: decision.epoch)
    }

    /// A shared start lands between 200 ms ticks; run one extra tick on the anchor itself.
    private func scheduleAnchorTick(room: TogetherRoom, serverNow: Double) {
        guard room.state == .playing,
              Double(room.anchorServerTimeMS) > serverNow,
              room.anchorServerTimeMS != scheduledAnchor else { return }
        scheduledAnchor = room.anchorServerTimeMS
        anchorTask?.cancel()
        let delayMS = Double(room.anchorServerTimeMS) - serverNow
        anchorTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delayMS.rounded(.up))), tolerance: .milliseconds(2))
            guard let self, !Task.isCancelled else { return }
            self.tick()
        }
    }

    private func performSeek(to seconds: Double, engine: AetherEngine) {
        if streamOffsetSeconds > 0 {
            let localTarget = seconds - streamOffsetSeconds
            let localLimit = max(engine.duration, engine.clock.bufferedPosition)
            let outsideWindow = localTarget < 0 || (localLimit > 0 && localTarget > localLimit)
            if outsideWindow {
                isReloading = true
                onReplay(Int64(max(0, seconds) * 1000))
                return
            }
        }
        let localTarget = max(0, seconds - streamOffsetSeconds)
        seekInFlight = true
        estimator.noteSeek(to: seconds, at: Self.now())
        Task { [weak self] in
            // Exact: a keyframe landing seconds away would just trigger another correction.
            await engine.seek(to: localTarget, exact: true)
            self?.seekInFlight = false
        }
    }

    private func applyRate(_ rate: Double, engine: AetherEngine) {
        appliedRate = rate
        estimator.setRate(rate, at: Self.now())
        engine.setRate(Float(rate))
    }

    private func resetRate() {
        guard appliedRate != 1 else { return }
        appliedRate = 1
        estimator.setRate(1, at: Self.now())
        engine?.setRate(1)
    }

    // MARK: - Local intents

    /// False (and a notice) when this member can't control playback.
    func mayControl(_ message: String = "Only the host can control playback") -> Bool {
        guard let session else { return true }
        if session.canControl { return true }
        showNotice(message)
        return false
    }

    /// Play/Pause in a room: in the lobby, toggles this member's Start vote (anyone can vote,
    /// even in host-only mode); otherwise play asks the room and pause freezes on this frame.
    func requestPlayPause() {
        guard let session else { return }
        if session.room.state == .lobby {
            guard session.canWatch else { return }
            let nextReady = !(session.me?.startReady ?? false)
            Task { await send { try await session.setStartReady(nextReady) } }
            return
        }
        guard mayControl() else { return }
        if session.room.state == .paused {
            Task { await send { try await session.control(.play) } }
            return
        }
        syncState.hold(for: TogetherSyncState.pauseHold, seq: session.room.seq, now: Self.now())
        let positionMS = Int64(max(0, preciseTime()) * 1000)
        engine?.pause()
        Task { await send { try await session.control(.pause, positionMS: positionMS) } }
    }

    /// A seek the viewer made here (already applied locally): holds corrections and sends it to
    /// the room, debounced so rapid clicks coalesce. `thenPlay` resumes the room after it lands.
    func noteLocalSeek(to seconds: Double, immediate: Bool = false, thenPlay: Bool = false) {
        guard let session else { return }
        syncState.hold(for: TogetherSyncState.seekHold, seq: session.room.seq, now: Self.now())
        estimator.noteSeek(to: seconds, at: Self.now())
        seekSendTask?.cancel()
        let positionMS = Int64(max(0, seconds) * 1000)
        seekSendTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: Self.seekSendDebounce)
            }
            guard let self, !Task.isCancelled else { return }
            await self.send { try await session.control(.seek, positionMS: positionMS) }
            if thenPlay, session.room.state == .paused, !Task.isCancelled {
                await self.send { try await session.control(.play) }
            }
        }
    }

    /// Changes the item for everyone (next episode). `silent` skips the host-only notice, for
    /// automatic transitions every member's player attempts.
    func requestSetItem(_ itemID: String, silent: Bool = false) {
        guard let session else { return }
        guard session.canControl else {
            if !silent { showNotice("Only the host can change what’s playing") }
            return
        }
        Task { await send { try await session.control(.setItem, itemID: itemID) } }
    }

    private func send(_ operation: () async throws -> Void) async {
        do {
            try await operation()
        } catch {
            showNotice(WatchTogetherCoordinator.message(for: error))
        }
    }

    // MARK: - Notices

    func showNotice(_ message: String, seconds: Double = 3.5) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.notice = nil
        }
    }

    private static func now() -> Double {
        ProcessInfo.processInfo.systemUptime
    }
}
