import Foundation
import Testing
@testable import LuneKit

@Suite("When a stream's end isn't the film's end")
struct StreamEndingTests {
    @Test("Only a proven fault counts")
    func failures() {
        #expect(StreamFailure(header: "unreadable") == .unreadable)
        #expect(StreamFailure(header: "Missing") == .missing)
        #expect(StreamFailure(header: "server") == .server)
        for unproven in ["conversion", "interrupted", "", "something-new", nil] {
            #expect(StreamFailure(header: unproven) == nil)
        }
    }

    @Test("A film that ends near its stated length, or states none, has ended")
    func early() {
        #expect(!StreamEnding.isEarly(positionSeconds: 5_997.5, statedDurationMS: 6_000_000))
        #expect(!StreamEnding.isEarly(positionSeconds: 100, statedDurationMS: 0))
        #expect(StreamEnding.isEarly(positionSeconds: 3_000, statedDurationMS: 6_000_000))
    }

    @Test("A film watched before, or played to its credits or 92%, is saved as watched")
    func mark() {
        func mark(_ played: Double, watched: Bool? = false, credits: Int64? = nil) -> Bool? {
            let segments = credits.map { [SkipSegment(kind: "outro", startMS: $0, endMS: 1_000_000, source: "chapter")] } ?? []
            return StreamEnding.watchedMark(
                playedSeconds: played, durationSeconds: 1000, segments: segments, wasWatched: watched
            )
        }
        #expect(mark(500) == false)
        #expect(mark(500, watched: true) == true)
        #expect(mark(920) == true)
        #expect(mark(880, credits: 870_000) == true)
        #expect(mark(860, credits: 870_000) == false)
        // Not known whether it was watched before: the server decides, unless it played far enough.
        #expect(mark(500, watched: nil) == nil)
        #expect(mark(920, watched: nil) == true)
    }

    @Test("Opening or skipping into the credits isn't having played into them")
    func played() {
        var position = WatchedPosition(startSeconds: 950, now: 0)
        #expect(position.playedSeconds == 0)
        position.note(950.5, now: 0.5)
        #expect(position.playedSeconds == 950.5)
        position.seek(to: 100, now: 1)
        position.note(100.5, now: 1.5)
        position.seek(to: 980, now: 2)
        position.note(1000, now: 2.1)
        #expect(position.seconds == 980)
        #expect(position.playedSeconds == 100.5)
    }

    @Test("A jump to the stated length isn't watching, and neither is a seek until it plays")
    func watched() {
        var position = WatchedPosition(startSeconds: 100, now: 0)
        position.note(100.5, now: 0.5)
        position.note(101, now: 1)
        position.note(6000, now: 1.2)
        #expect(position.seconds == 101)
        // A seek from the lock screen: counted once it plays on from there.
        position.note(6000.5, now: 1.7)
        #expect(position.seconds == 6000.5)
        position.seek(to: 30, now: 2)
        #expect(position.seconds == 30)
    }
}
