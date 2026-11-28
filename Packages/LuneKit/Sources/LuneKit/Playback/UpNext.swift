import Foundation

/// When the Up Next screen takes over, shared by both Apple TV players and matching lune-web's
/// `TheaterPlayer`: it starts with the closing credits (the last `outro` segment that runs to
/// within `creditsEndWindowMS` of the end) and counts down `creditsCountdownSeconds`; without
/// such credits it starts when the file ends and counts down `endOfFileCountdownSeconds`.
public enum UpNextPhase: Sendable, Hashable {
    /// The closing credits are playing; the episode plays on in the corner card.
    case credits
    /// The file has ended; the last frame stays in the corner card.
    case ended

    /// Seconds the screen counts down before playing the next episode.
    public var countdownSeconds: Int {
        switch self {
        case .credits: return UpNextTiming.creditsCountdownSeconds
        case .ended: return UpNextTiming.endOfFileCountdownSeconds
        }
    }
}

public enum UpNextTiming {
    public static let creditsCountdownSeconds = 10
    public static let endOfFileCountdownSeconds = 5
    /// An `outro` ending this close to the end of the file counts as the closing credits.
    public static let creditsEndWindowMS: Int64 = 20_000
    /// The credits phase ends this close to the end of the file, where `.ended` takes over.
    static let endGuardMS: Int64 = 1_000

    /// Start of the closing credits: the last `outro` segment ending within
    /// `creditsEndWindowMS` of the end. Nil when there is none (or the duration is unknown).
    public static func creditsStartMS(segments: [SkipSegment], durationMS: Int64) -> Int64? {
        guard durationMS > 0 else { return nil }
        return segments
            .filter { $0.kind == "outro" && $0.endMS >= durationMS - creditsEndWindowMS && $0.startMS < durationMS }
            .map(\.startMS)
            .max()
    }

    /// The Up Next phase at `positionMS`, or nil while the episode should stay full screen.
    /// Callers still check that there is a next episode, autoplay is on and it wasn't dismissed.
    public static func phase(
        positionMS: Int64,
        durationMS: Int64,
        segments: [SkipSegment],
        hasEnded: Bool
    ) -> UpNextPhase? {
        if hasEnded { return .ended }
        guard let start = creditsStartMS(segments: segments, durationMS: durationMS) else { return nil }
        return positionMS >= start && positionMS < durationMS - endGuardMS ? .credits : nil
    }

    /// The countdown an Up Next phase starts from. Moving from the credits to the end of the
    /// file never lengthens a countdown that is already running.
    public static func startingCountdown(for phase: UpNextPhase, current: Int?) -> Int {
        switch phase {
        case .credits: return creditsCountdownSeconds
        case .ended: return min(current ?? endOfFileCountdownSeconds, endOfFileCountdownSeconds)
        }
    }
}
