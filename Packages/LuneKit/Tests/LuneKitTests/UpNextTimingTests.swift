import Testing
@testable import LuneKit

@Suite("Up Next timing")
struct UpNextTimingTests {
    let duration: Int64 = 1_440_000

    @Test("Starts at the last outro that runs to the end")
    func creditsStart() {
        let segments = [
            SkipSegment(kind: "intro", startMS: 60_000, endMS: 150_000),
            SkipSegment(kind: "outro", startMS: 600_000, endMS: 700_000),
            SkipSegment(kind: "outro", startMS: 1_350_000, endMS: 1_430_000),
            SkipSegment(kind: "preview", startMS: 1_430_000, endMS: duration),
        ]
        #expect(UpNextTiming.creditsStartMS(segments: segments, durationMS: duration) == 1_350_000)
        #expect(UpNextTiming.phase(positionMS: 1_349_000, durationMS: duration, segments: segments, hasEnded: false) == nil)
        #expect(UpNextTiming.phase(positionMS: 1_350_000, durationMS: duration, segments: segments, hasEnded: false) == .credits)
        #expect(UpNextTiming.phase(positionMS: duration - 500, durationMS: duration, segments: segments, hasEnded: false) == nil)
    }

    @Test("Credits that end early, previews and unknown durations don't count")
    func notCredits() {
        let early = [SkipSegment(kind: "outro", startMS: 1_300_000, endMS: 1_400_000)]
        #expect(UpNextTiming.creditsStartMS(segments: early, durationMS: duration) == nil)
        let preview = [SkipSegment(kind: "preview", startMS: 1_400_000, endMS: duration)]
        #expect(UpNextTiming.creditsStartMS(segments: preview, durationMS: duration) == nil)
        let credits = [SkipSegment(kind: "outro", startMS: 1_400_000, endMS: duration)]
        #expect(UpNextTiming.creditsStartMS(segments: credits, durationMS: 0) == nil)
    }

    @Test("End of file shows Up Next with a 5 second countdown")
    func endOfFile() {
        #expect(UpNextTiming.phase(positionMS: 0, durationMS: duration, segments: [], hasEnded: true) == .ended)
        #expect(UpNextTiming.startingCountdown(for: .credits, current: 3) == 10)
        #expect(UpNextTiming.startingCountdown(for: .ended, current: nil) == 5)
        #expect(UpNextTiming.startingCountdown(for: .ended, current: 8) == 5)
        #expect(UpNextTiming.startingCountdown(for: .ended, current: 2) == 2)
    }
}
