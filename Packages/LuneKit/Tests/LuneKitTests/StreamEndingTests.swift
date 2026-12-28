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
        #expect(mark(0, watched: true) == true)
        #expect(mark(0, watched: false) == false)
        #expect(mark(920) == true)
        #expect(mark(880, credits: 870_000) == true)
        #expect(mark(860, credits: 870_000) == false)
        // Not known whether it was watched before: the server decides, unless it played far enough.
        #expect(mark(500, watched: nil) == nil)
        #expect(mark(920, watched: nil) == true)
    }

    @Test("Only an ended-stream probe counts as watched when closed mid-probe, never an error probe")
    func failureProbeState() {
        #expect(!StreamFailureProbe.none.isActive)
        #expect(!StreamFailureProbe.none.countsAsCompletedOnClose)

        #expect(StreamFailureProbe.ended.isActive)
        #expect(StreamFailureProbe.ended.countsAsCompletedOnClose)

        #expect(StreamFailureProbe.error.isActive)
        #expect(!StreamFailureProbe.error.countsAsCompletedOnClose)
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

    @Test("Probe position is at least 1 ms so failures at 0:00 still ask about cut-off files")
    func probePosition() {
        #expect(StreamEnding.probePositionMS(seconds: 0) == 1)
        #expect(StreamEnding.probePositionMS(seconds: -5) == 1)
        #expect(StreamEnding.probePositionMS(seconds: .nan) == 1)
        #expect(StreamEnding.probePositionMS(seconds: 20.5) == 20_500)
    }

    @Test("Startup stall check runs only for resumed loads that haven't played yet and aren't near the end")
    func startupStallCheck() {
        // Resumed at 20 s of a 60 s film with nothing played yet -> check.
        #expect(StreamEnding.shouldCheckStartupStall(startSeconds: 20, playedSeconds: 0, statedDurationMS: 60_000))
        // Once playback advances even slightly -> don't check.
        #expect(!StreamEnding.shouldCheckStartupStall(startSeconds: 20, playedSeconds: 20.2, statedDurationMS: 60_000))
        // Starting from 0:00 -> don't check via startup stall (handled by normal error/end paths).
        #expect(!StreamEnding.shouldCheckStartupStall(startSeconds: 0, playedSeconds: 0, statedDurationMS: 60_000))
        // Already near the end -> don't check.
        #expect(!StreamEnding.shouldCheckStartupStall(startSeconds: 58, playedSeconds: 0, statedDurationMS: 60_000))
        // Unknown duration -> don't check.
        #expect(!StreamEnding.shouldCheckStartupStall(startSeconds: 20, playedSeconds: 0, statedDurationMS: 0))
    }

    @Test("streamFailure reads server proof headers and returns nil without proof or on older servers")
    func streamFailureClient() async {
        final class StreamFailureProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, [String: String]))?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let (status, headers) = Self.handler?(request) ?? (204, [:])
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: headers
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StreamFailureProtocol.self]
        let client = LuneClient(
            baseURL: URL(string: "http://127.0.0.1:5871")!,
            sessionConfiguration: config
        )

        var seenExplainAt: String?
        var seenRange: String?
        StreamFailureProtocol.handler = { req in
            seenExplainAt = req.value(forHTTPHeaderField: "X-Lune-Explain-At")
            seenRange = req.value(forHTTPHeaderField: "Range")
            return (204, ["X-Lune-Stream-Failure": "unreadable"])
        }
        let proven = await client.streamFailure(
            streamPath: "/stream/direct/tok",
            positionMS: StreamEnding.probePositionMS(seconds: 20)
        )
        #expect(proven == .unreadable)
        #expect(seenExplainAt == "20000")
        #expect(seenRange == "bytes=0-0")

        // Older v0.10.2 server returns media bytes without X-Lune-Stream-Failure -> nil.
        StreamFailureProtocol.handler = { _ in (206, ["Content-Type": "video/mp4"]) }
        #expect(await client.streamFailure(streamPath: "/stream/direct/tok", positionMS: 20_000) == nil)

        // Server unsure ("interrupted") -> nil (not proven).
        StreamFailureProtocol.handler = { _ in (204, ["X-Lune-Stream-Failure": "interrupted"]) }
        #expect(await client.streamFailure(streamPath: "/stream/direct/tok", positionMS: 20_000) == nil)
    }
}
