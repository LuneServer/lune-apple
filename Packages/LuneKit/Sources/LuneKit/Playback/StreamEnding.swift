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

/// When a stream's end isn't the film's end. Without proof from the server a film that ends has
/// ended: plenty of good files stop a little before the length they state.
public enum StreamEnding {
    /// How close to the stated length counts as the end. Lengths are rounded.
    public static let slackSeconds: Double = 3
    /// From here on a film counts as watched, whatever happens to its file.
    public static let watchedFraction: Double = 0.92

    /// Whether the end came early enough to ask the server about it.
    public static func isEarly(positionSeconds: Double, statedDurationMS: Int64) -> Bool {
        statedDurationMS > 0 && Double(statedDurationMS) / 1000.0 - positionSeconds > slackSeconds
    }

    /// Whether a proven failure may save the film as unfinished: never once it was played to its
    /// credits or 92%, nor if it was already watched when it was opened.
    public static func mayMarkUnfinished(
        positionSeconds: Double,
        durationSeconds: Double,
        segments: [SkipSegment],
        wasWatched: Bool
    ) -> Bool {
        if wasWatched { return false }
        if durationSeconds > 0, positionSeconds / durationSeconds >= watchedFraction { return false }
        let positionMS = Int64(positionSeconds * 1000)
        return !segments.contains { $0.isCredits && positionMS >= $0.startMS }
    }
}

/// The last moment really watched, in seconds of the film. Seeking doesn't count until something
/// plays there, and neither does a jump to the stated length where a file breaks off.
public struct WatchedPosition: Sendable {
    /// How far ahead of the clock playback may move, for late ticks and small gaps.
    private static let jumpSlack: Double = 1

    public private(set) var seconds: Double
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
        if step > 0, step <= possible { seconds = position }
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
