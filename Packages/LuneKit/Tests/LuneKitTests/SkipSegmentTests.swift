import Foundation
import Testing
@testable import LuneKit

@Suite("Skip segments & auto-skip")
struct SkipSegmentTests {
    let intro = SkipSegment(kind: "intro", startMS: 60_000, endMS: 150_000, source: "introdb")
    let credits = SkipSegment(kind: "outro", startMS: 1_300_000, endMS: 1_440_000)
    let duration: Int64 = 1_440_000

    @Test("Decodes plan segments and auto-skip preferences")
    func decoding() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let segs = try decoder.decode([SkipSegment].self, from: Data("""
        [{"kind":"intro","start_ms":1000,"end_ms":50000,"source":"introdb"},{"kind":"outro","start_ms":9,"end_ms":10}]
        """.utf8))
        #expect(segs[0].source == "introdb" && segs[0].skipLabel == "Skip Intro")
        #expect(segs[1].source == "chapter" && segs[1].skipLabel == "Skip Credits")

        let prefs = try decoder.decode(UserPreferences.self, from: Data("""
        {"subtitles_enabled":false,"autoplay_next":true,"auto_skip_intro":"instant","auto_skip_credits":"bogus"}
        """.utf8))
        #expect(prefs.autoSkipIntro == .instant)
        #expect(prefs.autoSkipRecap == .countdown)
        #expect(prefs.autoSkipCredits == .off)
        #expect(prefs.showChapterMarkers)

        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any]
        #expect(encoded?["auto_skip_intro"] as? String == "instant")
        #expect(encoded?["show_chapter_markers"] as? Bool == true)
    }

    @Test("Merges adjacent same-kind chapters")
    func fromChapters() {
        let segs = SkipSegment.fromChapters([
            ChapterInfo(index: 0, startMS: 0, endMS: 60_000, kind: "chapter"),
            ChapterInfo(index: 1, startMS: 60_000, endMS: 90_000, kind: "intro"),
            ChapterInfo(index: 2, startMS: 90_000, endMS: 150_000, kind: "intro"),
        ])
        #expect(segs == [SkipSegment(kind: "intro", startMS: 60_000, endMS: 150_000)])
    }

    @Test("Countdown runs on the playhead and fires once")
    func countdown() {
        var tracker = SkipSegmentTracker(segments: [intro])
        let policy = AutoSkipPolicy()
        #expect(tracker.update(positionMS: 10_000, durationMS: duration, policy: policy) == .none)
        var state = tracker.update(positionMS: 60_000, durationMS: duration, policy: policy)
        #expect(state.segment == intro && state.countdownRemaining == 5 && !state.shouldSkipNow)
        state = tracker.update(positionMS: 61_500, durationMS: duration, policy: policy)
        #expect(state.countdownRemaining == 4)
        state = tracker.update(positionMS: 65_000, durationMS: duration, policy: policy)
        #expect(state.shouldSkipNow)
        tracker.markHandled(intro)
        // Seeking back into a handled segment shows the button only.
        state = tracker.update(positionMS: 70_000, durationMS: duration, policy: policy)
        #expect(state.segment == intro && state.countdownRemaining == nil && !state.shouldSkipNow)
    }

    @Test("Seeking back within a segment restarts the countdown")
    func countdownReanchors() {
        var tracker = SkipSegmentTracker(segments: [intro])
        _ = tracker.update(positionMS: 100_000, durationMS: duration, policy: AutoSkipPolicy())
        _ = tracker.update(positionMS: 103_000, durationMS: duration, policy: AutoSkipPolicy())
        let state = tracker.update(positionMS: 80_000, durationMS: duration, policy: AutoSkipPolicy())
        #expect(state.countdownRemaining == 5)
    }

    @Test("Several spans of one kind (TheIntroDB) each skip once")
    func severalIntros() throws {
        let segs = try LuneDateCoding.makeDecoder().decode([SkipSegment].self, from: Data("""
        [{"kind":"intro","start_ms":0,"end_ms":23000,"source":"theintrodb"},
         {"kind":"intro","start_ms":228000,"end_ms":246000,"source":"theintrodb"}]
        """.utf8))
        #expect(segs.allSatisfy { $0.source == "theintrodb" } && segs[0].id != segs[1].id)
        var tracker = SkipSegmentTracker(segments: segs)
        let instant = AutoSkipPolicy(intro: .instant)
        let first = tracker.update(positionMS: 1_000, durationMS: duration, policy: instant)
        #expect(first.segment == segs[0] && first.shouldSkipNow)
        tracker.markHandled(segs[0])
        let second = tracker.update(positionMS: 229_000, durationMS: duration, policy: instant)
        #expect(second.segment == segs[1] && second.shouldSkipNow)
    }

    @Test("Instant, off, and too little left")
    func modes() {
        var tracker = SkipSegmentTracker(segments: [intro])
        #expect(tracker.update(positionMS: 60_000, durationMS: duration, policy: AutoSkipPolicy(intro: .instant)).shouldSkipNow)
        var off = SkipSegmentTracker(segments: [intro])
        let state = off.update(positionMS: 60_000, durationMS: duration, policy: AutoSkipPolicy(intro: .off))
        #expect(state.segment == intro && state.countdownRemaining == nil && !state.shouldSkipNow)
        var nearEnd = SkipSegmentTracker(segments: [intro])
        #expect(!nearEnd.update(positionMS: 149_000, durationMS: duration, policy: AutoSkipPolicy(intro: .instant)).shouldSkipNow)
    }

    @Test("Credits auto-skip only for episodes that can advance")
    func creditsPolicy() {
        let movie = AutoSkipPolicy(credits: .instant, isEpisode: false, canAdvanceToNext: false)
        let finale = AutoSkipPolicy(credits: .instant, isEpisode: true, canAdvanceToNext: false)
        let episode = AutoSkipPolicy(credits: .instant, isEpisode: true, canAdvanceToNext: true)
        for policy in [movie, finale] {
            var tracker = SkipSegmentTracker(segments: [credits])
            let state = tracker.update(positionMS: 1_300_000, durationMS: duration, policy: policy)
            #expect(state.segment == credits && !state.shouldSkipNow && state.endsPlayback)
        }
        var tracker = SkipSegmentTracker(segments: [credits])
        let state = tracker.update(positionMS: 1_300_000, durationMS: duration, policy: episode)
        #expect(state.shouldSkipNow && state.endsPlayback)

        // Mid-roll credits followed by a stinger skip within the episode, even for a finale.
        let midCredits = SkipSegment(kind: "outro", startMS: 1_200_000, endMS: 1_300_000)
        var mid = SkipSegmentTracker(segments: [midCredits])
        let midState = mid.update(positionMS: 1_200_000, durationMS: duration, policy: finale)
        #expect(midState.shouldSkipNow && !midState.endsPlayback)
    }
}
