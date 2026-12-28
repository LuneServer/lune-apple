import Foundation
import Testing
@testable import LuneKit

@Suite("Title-clock playback negotiation", .serialized)
struct TitleClockPlaybackTests {
    private final class NegotiationMockProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var handler: ((URLRequest, Data?) throws -> (Int, Data))?
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            var body = request.httpBody
            if body == nil, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    data.append(buffer, count: count)
                }
                body = data
            }
            do {
                let (status, payload) = try Self.handler?(request, body) ?? (204, Data())
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: payload)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    private func makeClient() async -> LuneClient {
        let baseURL = URL(string: "http://127.0.0.1:5871")!
        let store = InMemoryTokenStore(
            credentials: StoredCredentials(
                serverURL: baseURL,
                sessionID: "auth-1",
                accessToken: "token-1",
                refreshToken: "refresh-1",
                expiresAt: Date().addingTimeInterval(600)
            )
        )
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NegotiationMockProtocol.self]
        let client = LuneClient(
            baseURL: baseURL,
            tokenStore: store,
            sessionConfiguration: config
        )
        _ = await client.loadStoredCredentials()
        return client
    }

    private func planJSON(
        sessionID: String,
        mode: String,
        resumeMS: Int64,
        durationMS: Int64 = 3_600_000,
        streamURL: String? = nil
    ) -> Data {
        let url = streamURL ?? (mode == "direct" ? "/stream/direct/\(sessionID)" : "/stream/hls/\(sessionID)/index.m3u8")
        let json = """
        {
          "session_id": "\(sessionID)",
          "item_id": "item-1",
          "mode": "\(mode)",
          "reason": "test",
          "video_copy": \(mode != "transcode"),
          "audio_copy": true,
          "stream_url": "\(url)",
          "mime_type": "\(mode == "direct" ? "video/mp4" : "application/vnd.apple.mpegurl")",
          "audio_tracks": [],
          "subtitles": [],
          "chapters": [],
          "transcode_enabled": true,
          "resume_position_ms": \(resumeMS),
          "duration_ms": \(durationMS),
          "expires_at": "2030-01-01T00:00:00Z"
        }
        """
        return Data(json.utf8)
    }

    private func decodeStartPositionMS(_ body: Data?) -> Int64? {
        guard let body,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let value = json["start_position_ms"] as? NSNumber else {
            return nil
        }
        return value.int64Value
    }

    @Test("Direct play negotiates once and seeks to the saved or explicit position")
    func directPlay() async throws {
        let client = await makeClient()
        var callCount = 0
        NegotiationMockProtocol.handler = { _, _ in
            callCount += 1
            return (200, planJSON(sessionID: "direct-1", mode: "direct", resumeMS: 120_000))
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(callCount == 1)
        #expect(result.plan.mode == "direct")
        #expect(result.plan.sessionID == "direct-1")
        #expect(result.resumeMS == 120_000)
        #expect(result.startSeconds(requestedStartMS: nil) == 120.0)
        #expect(result.engineStartPosition(requestedStartMS: nil) == 120.0)
        // Explicit 0 (Start Over) always beats saved resume position.
        #expect(result.startSeconds(requestedStartMS: 0) == nil)
        #expect(result.engineStartPosition(requestedStartMS: 0) == nil)
        // Explicit resume position beats server resume position.
        #expect(result.startSeconds(requestedStartMS: 45_000) == 45.0)
        #expect(result.engineStartPosition(requestedStartMS: 45_000) == 45.0)
    }

    @Test("Resumed remux re-negotiates from 0:00 so AetherEngine runs on the title clock")
    func remuxResumed() async throws {
        let client = await makeClient()
        var requestedStarts: [Int64?] = []
        NegotiationMockProtocol.handler = { _, body in
            let start = decodeStartPositionMS(body)
            requestedStarts.append(start)
            if requestedStarts.count == 1 {
                // Server snapped saved 125_000 ms to keyframe at 120_000 ms.
                return (200, planJSON(sessionID: "remux-preseek", mode: "remux", resumeMS: 120_000))
            }
            return (200, planJSON(sessionID: "remux-full", mode: "remux", resumeMS: 0))
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(requestedStarts == [nil, 0])
        #expect(result.plan.mode == "remux")
        #expect(result.plan.sessionID == "remux-full")
        #expect(result.plan.resumePositionMS == 0)
        #expect(result.resumeMS == 120_000)
        #expect(result.startSeconds(requestedStartMS: nil) == 120.0)
        #expect(result.engineStartPosition(requestedStartMS: nil) == 120.0)
    }

    @Test("Resumed remux with explicit start position preserves explicit start on the title clock")
    func remuxExplicitStart() async throws {
        let client = await makeClient()
        var requestedStarts: [Int64?] = []
        NegotiationMockProtocol.handler = { _, body in
            let start = decodeStartPositionMS(body)
            requestedStarts.append(start)
            if requestedStarts.count == 1 {
                return (200, planJSON(sessionID: "remux-1", mode: "remux", resumeMS: 58_000))
            }
            return (200, planJSON(sessionID: "remux-2", mode: "remux", resumeMS: 0))
        }

        var caps = ClientCapabilities()
        caps.startPositionMS = 60_000
        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: caps)
        #expect(requestedStarts == [60_000, 0])
        #expect(result.plan.sessionID == "remux-2")
        #expect(result.startSeconds(requestedStartMS: 60_000) == 60.0)
        #expect(result.engineStartPosition(requestedStartMS: 60_000) == 60.0)
    }

    @Test("Remux started from the top negotiates once")
    func remuxFromTop() async throws {
        let client = await makeClient()
        var callCount = 0
        NegotiationMockProtocol.handler = { _, _ in
            callCount += 1
            return (200, planJSON(sessionID: "remux-top", mode: "remux", resumeMS: 0))
        }

        var caps = ClientCapabilities()
        caps.startPositionMS = 0
        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: caps)
        #expect(callCount == 1)
        #expect(result.plan.sessionID == "remux-top")
        #expect(result.startSeconds(requestedStartMS: 0) == nil)
        #expect(result.engineStartPosition(requestedStartMS: 0) == nil)
    }

    @Test("Resumed transcode re-negotiates from 0:00 on the title clock")
    func transcodeResumed() async throws {
        let client = await makeClient()
        var requestedStarts: [Int64?] = []
        NegotiationMockProtocol.handler = { _, body in
            let start = decodeStartPositionMS(body)
            requestedStarts.append(start)
            if requestedStarts.count == 1 {
                return (200, planJSON(sessionID: "tx-1", mode: "transcode", resumeMS: 900_000))
            }
            return (200, planJSON(sessionID: "tx-2", mode: "transcode", resumeMS: 0))
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(requestedStarts == [nil, 0])
        #expect(result.plan.mode == "transcode")
        #expect(result.plan.sessionID == "tx-2")
        #expect(result.resumeMS == 900_000)
        #expect(result.startSeconds(requestedStartMS: nil) == 900.0)
        #expect(result.engineStartPosition(requestedStartMS: nil) == 900.0)
    }

    @Test("HLS stream with unknown duration doesn't re-negotiate or double-seek")
    func unknownDurationHLS() async throws {
        let client = await makeClient()
        var callCount = 0
        NegotiationMockProtocol.handler = { _, _ in
            callCount += 1
            return (200, planJSON(sessionID: "remux-nodur", mode: "remux", resumeMS: 300_000, durationMS: 0))
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(callCount == 1)
        #expect(result.plan.sessionID == "remux-nodur")
        #expect(result.startSeconds(requestedStartMS: nil) == 300.0)
        // Server pre-seeked the HLS stream, so AetherEngine must not seek a second time.
        #expect(result.engineStartPosition(requestedStartMS: nil) == nil)
    }

    @Test("Failed follow-up negotiation stops the initial server session")
    func followUpFailureCleansUpInitialSession() async {
        let client = await makeClient()
        let state = LockedPaths()
        NegotiationMockProtocol.handler = { req, _ in
            let method = req.httpMethod ?? ""
            let path = req.url?.path ?? ""
            state.append("\(method) \(path)")
            if method == "POST", state.count == 1 {
                return (200, planJSON(sessionID: "remux-stale", mode: "remux", resumeMS: 90_000))
            }
            if method == "POST" {
                return (503, Data(#"{"detail":"server is busy; try again shortly"}"#.utf8))
            }
            return (204, Data())
        }

        do {
            _ = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
            Issue.record("Expected follow-up negotiation failure to throw")
        } catch {
            // Expected.
        }

        // Wait briefly for the detached cleanup DELETE to fire.
        for _ in 0 ..< 40 {
            if state.all.contains("DELETE /api/v1/playback/sessions/remux-stale") { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(state.all.contains("DELETE /api/v1/playback/sessions/remux-stale"))
    }

    private final class LockedPaths: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func append(_ item: String) {
            lock.lock(); defer { lock.unlock() }
            items.append(item)
        }
        var count: Int {
            lock.lock(); defer { lock.unlock() }
            return items.count
        }
        var all: [String] {
            lock.lock(); defer { lock.unlock() }
            return items
        }
    }
}
