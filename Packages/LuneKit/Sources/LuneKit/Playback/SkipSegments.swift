import Foundation

/// A skippable span of playback (`PlaybackPlan.segments`, mirroring `segments.Segment` in `lune`).
public struct SkipSegment: Codable, Sendable, Hashable, Identifiable {
    /// `intro`, `recap`, `outro` (end credits) or `preview` (next-episode preview).
    public let kind: String
    public let startMS: Int64
    public let endMS: Int64
    /// `chapter` (container chapter marker), `theintrodb` (theintrodb.org community timestamps) or
    /// `introdb` (introdb.app community timestamps). Kept a `String` so future sources still decode.
    public let source: String

    public var id: String { "\(kind)-\(startMS)" }

    public init(kind: String, startMS: Int64, endMS: Int64, source: String = "chapter") {
        self.kind = kind
        self.startMS = startMS
        self.endMS = endMS
        self.source = source
    }

    public var isSkippable: Bool {
        switch kind {
        case "intro", "outro", "recap", "preview": return endMS > startMS
        default: return false
        }
    }

    /// Outro (credits) and next-episode preview segments, governed by `auto_skip_credits`.
    public var isCredits: Bool { kind == "outro" || kind == "preview" }

    public var skipLabel: String {
        switch kind {
        case "intro": return "Skip Intro"
        case "outro": return "Skip Credits"
        case "recap": return "Skip Recap"
        case "preview": return "Skip Preview"
        default: return "Skip"
        }
    }

    /// Countdown label, e.g. "Skipping Intro in 3".
    public func countdownLabel(_ seconds: Int) -> String {
        let noun: String
        switch kind {
        case "intro": noun = "Intro"
        case "outro": noun = "Credits"
        case "recap": noun = "Recap"
        case "preview": noun = "Preview"
        default: noun = ""
        }
        return noun.isEmpty ? "Skipping in \(seconds)" : "Skipping \(noun) in \(seconds)"
    }

    /// Whether the segment runs to (within 3 s of) the end of the media, so skipping it ends playback.
    public func reachesEnd(durationMS: Int64) -> Bool {
        durationMS > 0 && endMS >= durationMS - 3_000
    }

    func contains(_ positionMS: Int64) -> Bool {
        positionMS >= startMS && positionMS < endMS
    }

    /// Skippable chapters as segments, for servers that predate `PlaybackPlan.segments`.
    /// Adjacent chapters of one kind ("OP Part 1", "OP Part 2") merge, like the server does.
    public static func fromChapters(_ chapters: [ChapterInfo]) -> [SkipSegment] {
        var out: [SkipSegment] = []
        for chapter in chapters where chapter.isSkippable && chapter.endMS > chapter.startMS {
            if let last = out.last, last.kind == chapter.kind, chapter.startMS - last.endMS <= 1_000 {
                out[out.count - 1] = SkipSegment(
                    kind: last.kind,
                    startMS: last.startMS,
                    endMS: max(last.endMS, chapter.endMS),
                    source: "chapter"
                )
            } else {
                out.append(SkipSegment(kind: chapter.kind, startMS: chapter.startMS, endMS: chapter.endMS, source: "chapter"))
            }
        }
        return out
    }

    enum CodingKeys: String, CodingKey {
        case kind, source
        case startMS = "start_ms"
        case endMS = "end_ms"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        startMS = try c.decode(Int64.self, forKey: .startMS)
        endMS = try c.decode(Int64.self, forKey: .endMS)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "chapter"
    }
}

/// Per-user auto-skip setting (`UserPreferences.auto_skip_*`).
public enum AutoSkipMode: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Show the Skip button only.
    case off
    /// Skip after a `SkipSegmentTracker.countdownSeconds` countdown the viewer can cancel.
    case countdown
    /// Skip as soon as the segment starts.
    case instant

    public static let defaultIntro: AutoSkipMode = .countdown
    public static let defaultRecap: AutoSkipMode = .countdown
    public static let defaultCredits: AutoSkipMode = .off

    public var id: String { rawValue }

    /// Parses a server value; nil for missing or unknown values (callers use the default).
    public init?(serverValue: String?) {
        guard let raw = serverValue?.trimmingCharacters(in: .whitespaces).lowercased(),
              let mode = AutoSkipMode(rawValue: raw) else { return nil }
        self = mode
    }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .countdown: return "After \(SkipSegmentTracker.countdownSeconds) Seconds"
        case .instant: return "Instantly"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AutoSkipMode(serverValue: raw) ?? .off
    }
}

/// What the current playback context allows auto-skip to do.
public struct AutoSkipPolicy: Sendable, Equatable {
    public var intro: AutoSkipMode
    public var recap: AutoSkipMode
    public var credits: AutoSkipMode
    /// Credits only auto-skip for episodes; movie credits are never skipped automatically.
    public var isEpisode: Bool
    /// Whether skipping credits that run to the end may start the next episode
    /// (a next episode exists and Autoplay Next Episode is on).
    public var canAdvanceToNext: Bool

    public init(
        intro: AutoSkipMode = .defaultIntro,
        recap: AutoSkipMode = .defaultRecap,
        credits: AutoSkipMode = .defaultCredits,
        isEpisode: Bool = false,
        canAdvanceToNext: Bool = false
    ) {
        self.intro = intro
        self.recap = recap
        self.credits = credits
        self.isEpisode = isEpisode
        self.canAdvanceToNext = canAdvanceToNext
    }

    public init(preferences: UserPreferences?, isEpisode: Bool, canAdvanceToNext: Bool) {
        let prefs = preferences ?? UserPreferences()
        self.init(
            intro: prefs.autoSkipIntro,
            recap: prefs.autoSkipRecap,
            credits: prefs.autoSkipCredits,
            isEpisode: isEpisode,
            canAdvanceToNext: canAdvanceToNext
        )
    }

    public func mode(for segment: SkipSegment, durationMS: Int64) -> AutoSkipMode {
        switch segment.kind {
        case "intro": return intro
        case "recap": return recap
        case "outro", "preview":
            guard isEpisode else { return .off }
            // Credits that run to the end would end playback: only auto-skip into the next episode.
            if segment.reachesEnd(durationMS: durationMS) && !canAdvanceToNext { return .off }
            return credits
        default: return .off
        }
    }
}

/// The skip UI state for the current playhead.
public struct SkipState: Sendable, Equatable {
    /// The segment under the playhead, if any.
    public var segment: SkipSegment?
    /// Whole seconds left on an auto-skip countdown, when one is running.
    public var countdownRemaining: Int?
    /// The player should skip `segment` now (auto-skip fired). Act on it once, then call
    /// `SkipSegmentTracker.markHandled(_:)`.
    public var shouldSkipNow: Bool
    /// Skipping `segment` ends the media (credits to the end): play the next episode or finish.
    public var endsPlayback: Bool

    public static let none = SkipState(segment: nil, countdownRemaining: nil, shouldSkipNow: false, endsPlayback: false)

    public init(segment: SkipSegment?, countdownRemaining: Int?, shouldSkipNow: Bool, endsPlayback: Bool) {
        self.segment = segment
        self.countdownRemaining = countdownRemaining
        self.shouldSkipNow = shouldSkipNow
        self.endsPlayback = endsPlayback
    }
}

/// Tracks which segment is under the playhead and drives auto-skip, shared by both players.
///
/// Countdowns run on the playhead, so pausing pauses them. A segment auto-skips at most once per
/// playback: once it is skipped or its countdown is cancelled (or the viewer seeks back into a
/// segment that was already handled) it only shows the Skip button.
public struct SkipSegmentTracker: Sendable {
    public static let countdownSeconds = 5
    /// Auto-skip doesn't fire when less than this much of the segment is left.
    static let minimumRemainingMS: Int64 = 2_000

    public private(set) var segments: [SkipSegment]
    private var handled: Set<String> = []
    private var countdownAnchor: (id: String, positionMS: Int64)?

    public init(segments: [SkipSegment] = []) {
        self.segments = segments.filter(\.isSkippable).sorted { $0.startMS < $1.startMS }
    }

    /// Starts tracking a new media item.
    public mutating func reset(segments: [SkipSegment]) {
        self = SkipSegmentTracker(segments: segments)
    }

    /// The segment under `positionMS`.
    public func segment(at positionMS: Int64) -> SkipSegment? {
        segments.first { $0.contains(positionMS) }
    }

    /// Marks a segment as skipped or cancelled so it never auto-skips again this playback.
    public mutating func markHandled(_ segment: SkipSegment) {
        handled.insert(segment.id)
        if countdownAnchor?.id == segment.id { countdownAnchor = nil }
    }

    public func isHandled(_ segment: SkipSegment) -> Bool {
        handled.contains(segment.id)
    }

    /// Evaluates the playhead. Call it on every time update.
    public mutating func update(positionMS: Int64, durationMS: Int64, policy: AutoSkipPolicy) -> SkipState {
        guard let segment = segment(at: positionMS) else {
            countdownAnchor = nil
            return .none
        }
        let endsPlayback = segment.isCredits && segment.reachesEnd(durationMS: durationMS)
        let buttonOnly = SkipState(segment: segment, countdownRemaining: nil, shouldSkipNow: false, endsPlayback: endsPlayback)
        guard !handled.contains(segment.id) else { return buttonOnly }

        let mode = policy.mode(for: segment, durationMS: durationMS)
        let effectiveEnd = durationMS > 0 ? min(segment.endMS, durationMS) : segment.endMS
        guard mode != .off, endsPlayback || effectiveEnd - positionMS >= Self.minimumRemainingMS else {
            countdownAnchor = nil
            return buttonOnly
        }

        switch mode {
        case .off:
            return buttonOnly
        case .instant:
            return SkipState(segment: segment, countdownRemaining: nil, shouldSkipNow: true, endsPlayback: endsPlayback)
        case .countdown:
            // (Re)anchor on entry, and after seeking backwards within the segment.
            if countdownAnchor?.id != segment.id || positionMS < (countdownAnchor?.positionMS ?? 0) {
                countdownAnchor = (segment.id, positionMS)
            }
            let elapsed = positionMS - (countdownAnchor?.positionMS ?? positionMS)
            let remainingMS = Int64(Self.countdownSeconds) * 1_000 - elapsed
            if remainingMS <= 0 {
                return SkipState(segment: segment, countdownRemaining: 0, shouldSkipNow: true, endsPlayback: endsPlayback)
            }
            let seconds = Int((remainingMS + 999) / 1_000)
            return SkipState(segment: segment, countdownRemaining: seconds, shouldSkipNow: false, endsPlayback: endsPlayback)
        }
    }
}
