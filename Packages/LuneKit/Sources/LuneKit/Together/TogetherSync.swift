import Foundation

// Pure Watch Together sync logic, shared by every player. The numbers here were tuned in live
// two-client tests against lune-web's `TheaterPlayer` sync loop; keep them in step with it.

// MARK: - Join Codes

/// Join codes are 6 characters from a look-alike-free alphabet, shown as `ABC-DEF`.
public enum TogetherCode {
    public static let length = 6

    /// Uppercases and strips everything but A–Z / 0–9 (separators, spaces), like the server's
    /// `NormalizeCode`.
    public static func normalize(_ raw: String) -> String {
        String(raw.uppercased().unicodeScalars.filter { scalar in
            (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 48 && scalar.value <= 57)
        }.map(Character.init))
    }

    /// Normalizes typed input and caps it at `length` characters.
    public static func sanitizeInput(_ raw: String) -> String {
        String(normalize(raw).prefix(length))
    }

    /// `ABCDEF` → `ABC-DEF`; anything that isn't exactly 6 characters is returned as is.
    public static func format(_ code: String) -> String {
        let normalized = normalize(code)
        guard normalized.count == length else { return code }
        return "\(normalized.prefix(3))-\(normalized.suffix(3))"
    }

    public static func isComplete(_ raw: String) -> Bool {
        normalize(raw).count == length
    }
}

// MARK: - Clock Offset

/// NTP-style estimate of the offset between this device's wall clock and the server's.
///
/// Each heartbeat gives one sample: `offset = server_time_ms − (sendWall + rtt / 2)`. The last 8
/// samples are kept and the one with the lowest round trip wins, since queueing only ever adds
/// delay (and asymmetry) to a sample.
public struct TogetherClock: Sendable, Equatable {
    public static let maxSamples = 8

    public struct Sample: Sendable, Equatable {
        public let rttMS: Double
        public let offsetMS: Double
    }

    public private(set) var samples: [Sample] = []
    public private(set) var offsetMS: Double

    /// Seeds a rough offset from a snapshot's `server_time_ms` (create / join / get response).
    public init(seedServerTimeMS: Int64, localWallMS: Double) {
        offsetMS = Double(seedServerTimeMS) - localWallMS
    }

    public mutating func addSample(serverTimeMS: Int64, sendWallMS: Double, rttMS: Double) {
        let rtt = max(0, rttMS)
        samples.append(Sample(rttMS: rtt, offsetMS: Double(serverTimeMS) - (sendWallMS + rtt / 2)))
        if samples.count > Self.maxSamples {
            samples.removeFirst(samples.count - Self.maxSamples)
        }
        if let best = samples.min(by: { $0.rttMS < $1.rttMS }) {
            offsetMS = best.offsetMS
        }
    }

    /// Server-clock "now" in Unix ms for a local wall-clock reading.
    public func serverNow(localWallMS: Double) -> Double {
        localWallMS + offsetMS
    }
}

// MARK: - Shared Timeline

public enum TogetherTimeline {
    /// Where the shared timeline is at `serverNowMS`: `position_ms + max(0, now − anchor)` while
    /// playing, clamped to `[0, duration]`.
    public static func expectedPositionMS(room: TogetherRoom, serverNowMS: Double) -> Double {
        var position = Double(room.positionMS)
        if room.state == .playing, serverNowMS > Double(room.anchorServerTimeMS) {
            position += serverNowMS - Double(room.anchorServerTimeMS)
        }
        if let duration = room.durationMS, duration > 0 {
            position = min(position, Double(duration))
        }
        return max(0, position)
    }

    /// True during a synchronized start: the room is playing but its anchor is still ahead.
    public static func isCountingDown(room: TogetherRoom, serverNowMS: Double) -> Bool {
        room.state == .playing && serverNowMS < Double(room.anchorServerTimeMS)
    }

    /// Whole seconds left on a synchronized start (rounded up), nil when not counting down.
    public static func countdownSeconds(room: TogetherRoom, serverNowMS: Double) -> Int? {
        guard isCountingDown(room: room, serverNowMS: serverNowMS) else { return nil }
        return Int(((Double(room.anchorServerTimeMS) - serverNowMS) / 1000).rounded(.up))
    }
}

// MARK: - Rate Nudge

/// Closes small drift by nudging the playback rate instead of seeking.
///
/// `rate = clamp(1 − drift × 0.5, 0.92, 1.08)` with hysteresis so it doesn't flap around the
/// deadband: correction starts past 25 ms of drift (≈1.3 % speed, inaudible with a
/// pitch-preserving time-stretch) and keeps going until drift is back within 8 ms.
public struct TogetherRateController: Sendable, Equatable {
    public static let startThreshold = 0.025
    public static let stopThreshold = 0.008
    public static let gain = 0.5
    public static let minRate = 0.92
    public static let maxRate = 1.08

    public private(set) var isCorrecting = false

    public init() {}

    /// `drift` is local − expected, in seconds (positive: this player is ahead).
    public mutating func rate(forDrift drift: Double) -> Double {
        let absDrift = abs(drift)
        isCorrecting = isCorrecting ? absDrift > Self.stopThreshold : absDrift > Self.startThreshold
        guard isCorrecting else { return 1 }
        return Self.clampedRate(forDrift: drift)
    }

    public static func clampedRate(forDrift drift: Double) -> Double {
        min(maxRate, max(minRate, 1 - drift * gain))
    }

    public mutating func reset() {
        isCorrecting = false
    }
}

// MARK: - Playhead Estimate

/// A precise playhead from a player clock that only publishes at ~10 Hz.
///
/// Drift is corrected to within 8–25 ms, so reading a 100 ms-quantized clock directly would make
/// the rate nudge chase sampling noise. While playing, the last sample is extrapolated by the
/// elapsed monotonic time × rate (at most 1 s ahead). While paused after a seek, the commanded
/// target stands for the position when the clock settled within `seekSnapTolerance` of it: the
/// clock reports the presented frame's timestamp, up to a frame away from the target, and a
/// 40 ms paused tolerance would otherwise keep re-seeking.
public struct PlayheadEstimator: Sendable, Equatable {
    public static let maxExtrapolation = 1.0
    public static let seekSnapTolerance = 0.25

    public private(set) var sampleSeconds: Double = 0
    public private(set) var sampledAt: Double = 0
    public private(set) var isAdvancing = false
    public private(set) var rate: Double = 1
    public private(set) var seekTarget: Double?

    public init() {}

    /// A clock reading taken at monotonic time `at`.
    public mutating func sample(_ seconds: Double, at: Double) {
        guard seconds.isFinite else { return }
        sampleSeconds = seconds
        sampledAt = at
    }

    /// Whether the playhead is moving (playing and not stalled), as of monotonic time `at`.
    public mutating func setAdvancing(_ advancing: Bool, at: Double) {
        guard advancing != isAdvancing else { return }
        // Fold the time advanced so far into the sample, so the estimate doesn't jump.
        sampleSeconds = position(at: at)
        sampledAt = at
        isAdvancing = advancing
        if advancing { seekTarget = nil }
    }

    public mutating func setRate(_ newRate: Double, at: Double) {
        guard newRate != rate else { return }
        sampleSeconds = position(at: at)
        sampledAt = at
        rate = newRate
    }

    /// A seek was commanded to `target`.
    public mutating func noteSeek(to target: Double, at: Double) {
        seekTarget = target
        sampleSeconds = target
        sampledAt = at
    }

    public func position(at now: Double) -> Double {
        if !isAdvancing {
            if let seekTarget, abs(sampleSeconds - seekTarget) <= Self.seekSnapTolerance {
                return seekTarget
            }
            return sampleSeconds
        }
        let elapsed = min(Self.maxExtrapolation, max(0, now - sampledAt))
        return sampleSeconds + elapsed * rate
    }
}

// MARK: - Sync Planner

/// One reading of the local player, for `TogetherSyncState.tick`.
public struct TogetherPlayerSnapshot: Sendable, Equatable {
    /// The item this player has loaded (or is loading).
    public var itemID: String?
    /// Media is loaded and the engine is in a steady play/pause state.
    public var isLoaded: Bool
    /// Absolute media position, in seconds. Once the film has ended, how far it was watched.
    public var positionSeconds: Double
    /// The player intends to play (not paused).
    public var isPlaying: Bool
    public var isSeeking: Bool
    public var isBuffering: Bool
    public var hasEnded: Bool
    /// The rate the player is running at (1 normally).
    public var rate: Double

    public init(
        itemID: String?,
        isLoaded: Bool,
        positionSeconds: Double,
        isPlaying: Bool,
        isSeeking: Bool = false,
        isBuffering: Bool = false,
        hasEnded: Bool = false,
        rate: Double = 1
    ) {
        self.itemID = itemID
        self.isLoaded = isLoaded
        self.positionSeconds = positionSeconds
        self.isPlaying = isPlaying
        self.isSeeking = isSeeking
        self.isBuffering = isBuffering
        self.hasEnded = hasEnded
        self.rate = rate
    }
}

/// What the player should do after a tick.
public struct TogetherSyncDecision: Sendable, Equatable {
    public enum Transport: Sendable, Equatable {
        case none
        case play
        case pause
        case seek(toSeconds: Double)
        /// The film has ended here and the room has gone back: open it again at this position.
        case replay(fromSeconds: Double)
    }

    public var transport: Transport = .none
    /// A new playback rate to apply, nil to leave it.
    public var rate: Double?
    public var status: TogetherLocalStatus
    public var positionMS: Int64
    /// The epoch to report (never below 0).
    public var epoch: UInt64
    /// The room is on another item, or one this member can't watch: the player holds still.
    public var isHoldingForItem: Bool
    /// A synchronized start is pending on this item.
    public var isCountingDown: Bool

    public init(
        transport: Transport = .none,
        rate: Double? = nil,
        status: TogetherLocalStatus,
        positionMS: Int64,
        epoch: UInt64,
        isHoldingForItem: Bool = false,
        isCountingDown: Bool = false
    ) {
        self.transport = transport
        self.rate = rate
        self.status = status
        self.positionMS = positionMS
        self.epoch = epoch
        self.isHoldingForItem = isHoldingForItem
        self.isCountingDown = isCountingDown
    }
}

/// The per-player state of the Watch Together sync loop. Each `tick` (every 200 ms, at once when
/// `room.seq` changes, and exactly on a future anchor) compares the player with the shared
/// timeline and decides whether to seek, play, pause or nudge the rate, and what to report.
///
/// Port of lune-web's `TheaterPlayer` "Watch Together sync loop".
public struct TogetherSyncState: Sendable, Equatable {
    /// Seek when drift exceeds this while playing (seconds); smaller drift is rate-nudged.
    public static let playingSeekTolerance = 2.0
    /// Seek when drift exceeds this while paused: a paused seek is invisible and frame-accurate.
    public static let pausedSeekTolerance = 0.04
    /// Drift within which a paused player counts as aligned (ready).
    public static let pausedReadyTolerance = 1.0
    /// No new seek within this long of the last one.
    public static let seekCooldown = 1.0
    /// A local pause holds corrections this long (while `room.seq` is unchanged).
    public static let pauseHold = 2.0
    /// A local seek holds corrections this long.
    public static let seekHold = 2.5
    /// How far the room must be behind the end before a film that has ended here is opened again.
    public static let replaySlack = 5.0
    /// Rate changes smaller than this aren't applied.
    public static let rateEpsilon = 0.004

    /// Room epoch this player has caught up with; -1 until the first.
    public private(set) var syncedEpoch: Int64 = -1
    public private(set) var lastSeekAt: Double = -.greatestFiniteMagnitude
    public private(set) var holdUntil: Double = -.greatestFiniteMagnitude
    public private(set) var holdSeq: UInt64?
    public private(set) var rateController = TogetherRateController()

    public init() {}

    /// Stops corrections until `now + duration`, while the room's seq is still `seq`, so a local
    /// action isn't undone before the room reflects it.
    public mutating func hold(for duration: Double, seq: UInt64, now: Double) {
        holdUntil = now + duration
        holdSeq = seq
    }

    /// Forget the synced epoch (e.g. the player switched to another item).
    public mutating func resetEpoch() {
        syncedEpoch = -1
    }

    public mutating func resetRate() {
        rateController.reset()
    }

    public var reportedEpoch: UInt64 {
        UInt64(max(0, syncedEpoch))
    }

    public mutating func tick(
        room: TogetherRoom,
        serverNowMS: Double,
        canWatch: Bool,
        player: TogetherPlayerSnapshot,
        isUserScrubbing: Bool = false,
        seekInFlight: Bool = false,
        now: Double
    ) -> TogetherSyncDecision {
        let positionMS = Int64(max(0, player.positionSeconds) * 1000)
        let countingDown = room.itemID == player.itemID
            && TogetherTimeline.isCountingDown(room: room, serverNowMS: serverNowMS)

        if room.itemID != player.itemID || !canWatch {
            // The player is switching to the room's new item, or it's off-limits here: hold still.
            rateController.reset()
            return TogetherSyncDecision(
                transport: player.isPlaying ? .pause : .none,
                rate: player.rate != 1 ? 1 : nil,
                status: .loading,
                positionMS: positionMS,
                epoch: reportedEpoch,
                isHoldingForItem: true,
                isCountingDown: false
            )
        }
        guard player.isLoaded else {
            return TogetherSyncDecision(
                status: .loading,
                positionMS: positionMS,
                epoch: reportedEpoch,
                isCountingDown: countingDown
            )
        }

        let expected = TogetherTimeline.expectedPositionMS(room: room, serverNowMS: serverNowMS) / 1000
        let drift = player.positionSeconds - expected
        let wantPlaying = room.state == .playing && serverNowMS >= Double(room.anchorServerTimeMS)
        let held = now < holdUntil && room.seq == holdSeq
        let settling = player.isSeeking || seekInFlight || now - lastSeekAt < Self.seekCooldown
        let tolerance = wantPlaying ? Self.playingSeekTolerance : Self.pausedSeekTolerance

        if player.hasEnded {
            // An ended film can't seek or play on. There is nothing to wait for, unless the room
            // has gone back into the film.
            rateController.reset()
            var decision = TogetherSyncDecision(status: .ready, positionMS: positionMS, epoch: reportedEpoch, isCountingDown: countingDown)
            if player.rate != 1 { decision.rate = 1 }
            if drift > Self.replaySlack {
                decision.status = .loading
                if !held && !settling {
                    lastSeekAt = now
                    decision.transport = .replay(fromSeconds: expected)
                }
            } else {
                syncedEpoch = Int64(room.epoch)
                decision.epoch = reportedEpoch
            }
            return decision
        }

        var decision = TogetherSyncDecision(status: .loading, positionMS: positionMS, epoch: reportedEpoch, isCountingDown: countingDown)

        if !held && !isUserScrubbing {
            if abs(drift) > tolerance && !settling {
                lastSeekAt = now
                decision.transport = .seek(toSeconds: expected)
            } else if wantPlaying {
                if !player.isPlaying && !settling {
                    decision.transport = .play
                }
                let rate = rateController.rate(forDrift: drift)
                if abs(player.rate - rate) > Self.rateEpsilon {
                    decision.rate = rate
                }
            } else {
                if player.isPlaying { decision.transport = .pause }
                if player.rate != 1 { decision.rate = 1 }
                rateController.reset()
            }
        }

        let aligned = abs(drift) <= (wantPlaying ? Self.playingSeekTolerance : Self.pausedReadyTolerance)
        if aligned && !settling {
            syncedEpoch = Int64(room.epoch)
        }
        decision.epoch = reportedEpoch
        let mediaReady = !player.isSeeking && !seekInFlight && !player.isBuffering
        if mediaReady && aligned && syncedEpoch == Int64(room.epoch) {
            decision.status = .ready
        } else if wantPlaying && player.isPlaying {
            decision.status = .buffering
        } else {
            decision.status = .loading
        }
        return decision
    }
}
