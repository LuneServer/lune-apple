import Foundation

/// A fault the server has proven behind a stream that stopped early (`X-Lune-Stream-Failure`).
/// Everything else it can say (`conversion`, `interrupted`, nothing at all) proves nothing.
public enum StreamFailure: String, Sendable, Hashable {
    /// The file is damaged or cut off.
    case unreadable
    /// The file, or the drive it's on, isn't there.
    case missing
    /// The server had trouble reading or preparing it.
    case server

    public init?(header: String?) {
        guard let raw = header?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        self.init(rawValue: raw)
    }

    public var heading: String {
        self == .server ? "Playback stopped" : "This can’t be played to the end"
    }

    /// The same words as lune-web's `describeProblem`.
    public func message(isAdmin: Bool) -> String {
        switch self {
        case .unreadable:
            return "The file looks damaged or incomplete. Trying again may help. " + (isAdmin
                ? "If it doesn’t, the file probably needs replacing."
                : "If it doesn’t, tell the person who runs this server.")
        case .missing:
            return isAdmin
                ? "Lune can’t find the file. It may have been moved, or the drive it’s on may be offline."
                : "The server can’t find the file. Try again later, or tell the person who runs this server."
        case .server:
            return isAdmin
                ? "The server had trouble reading or preparing the video. Check its drives, free space and permissions."
                : "Something went wrong on the server. Try again in a few minutes. If it keeps happening, tell the person who runs it."
        }
    }
}

/// What a `streamFailure` probe is investigating. Only `.ended` means playback actually reached
/// the end of the stream (so closing mid-probe still counts as watched); `.error` must never mark
/// an unwatched title as watched.
public enum StreamFailureProbe: Sendable, Equatable {
    case none
    case ended
    case error

    public var isActive: Bool { self != .none }
    public var countsAsCompletedOnClose: Bool { self == .ended }
}

/// When a stream's end isn't the film's end. Without proof from the server a film that ends has
/// ended: plenty of good files stop a little before the length they state.
public enum StreamEnding {
    /// How close to the stated length counts as the end. Lengths are rounded.
    public static let slackSeconds: Double = 3
    /// From here on a film counts as watched, whatever happens to its file.
    public static let watchedFraction: Double = 0.92
    /// How long a resumed load may sit without advancing before we ask the server whether the
    /// file is cut off or missing at that position.
    public static let startupStallCheckDelaySeconds: Double = 5

    /// Whether the end came early enough to ask the server about it.
    public static func isEarly(positionSeconds: Double, statedDurationMS: Int64) -> Bool {
        statedDurationMS > 0 && Double(statedDurationMS) / 1000.0 - positionSeconds > slackSeconds
    }

    /// Position (ms) to send in `X-Lune-Explain-At`. The server treats `0` as unsure without
    /// checking whether the file is cut off, so a failure right at the start still asks about 1 ms.
    public static func probePositionMS(seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 1 }
        return max(1, Int64(seconds * 1000.0))
    }

    /// Whether a resumed load that hasn't moved the playhead yet should ask the server if the file
    /// is cut off or missing at that position. Only when opening partway through a title with a
    /// known length and nothing has played yet.
    public static func shouldCheckStartupStall(
        startSeconds: Double,
        playedSeconds: Double,
        statedDurationMS: Int64
    ) -> Bool {
        guard startSeconds.isFinite, startSeconds > 0, playedSeconds <= 0 else { return false }
        return isEarly(positionSeconds: startSeconds, statedDurationMS: statedDurationMS)
    }

    /// The watched mark to save when a proven failure stops the film. Watched if it already was
    /// when it was opened, or if it really played into its credits or to 92%; the server would
    /// otherwise work it out from the position alone and take the mark away. nil, leaving it to the
    /// server, when it isn't known whether the film was watched before.
    public static func watchedMark(
        playedSeconds: Double,
        durationSeconds: Double,
        segments: [SkipSegment],
        wasWatched: Bool?
    ) -> Bool? {
        if wasWatched == true { return true }
        if durationSeconds > 0, playedSeconds / durationSeconds >= watchedFraction { return true }
        let playedMS = Int64(playedSeconds * 1000)
        if segments.contains(where: { $0.isCredits && playedMS >= $0.startMS }) { return true }
        return wasWatched == nil ? nil : false
    }
}

/// How far a film has been watched, in seconds. A jump to the stated length, where a file breaks
/// off, doesn't count.
public struct WatchedPosition: Sendable {
    /// How far ahead of the clock playback may move, for late ticks and small gaps.
    private static let jumpSlack: Double = 1

    /// Where a retry should pick up: the last moment watched, or where the viewer went since.
    public private(set) var seconds: Double
    /// The last moment that really played. Opening or seeking somewhere doesn't move it.
    public private(set) var playedSeconds: Double = 0
    private var last: Double
    private var lastAt: Double

    public init(startSeconds: Double = 0, now: Double = ProcessInfo.processInfo.systemUptime) {
        seconds = startSeconds
        last = startSeconds
        lastAt = now
    }

    public mutating func note(_ position: Double, rate: Double = 1, now: Double = ProcessInfo.processInfo.systemUptime) {
        guard position.isFinite else { return }
        let step = position - last
        let possible = max(0, now - lastAt) * max(1, rate) + Self.jumpSlack
        if step > 0, step <= possible {
            seconds = position
            playedSeconds = position
        }
        last = position
        lastAt = now
    }

    /// The viewer went somewhere: that is where a retry should pick up.
    public mutating func seek(to position: Double, now: Double = ProcessInfo.processInfo.systemUptime) {
        seconds = position
        last = position
        lastAt = now
    }
}
