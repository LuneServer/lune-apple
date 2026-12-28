import Foundation
import Testing
@testable import LuneKit

@Suite("Title-clock playback negotiation", .serialized)
struct TitleClockPlaybackTests {
    private final class NegotiationMockProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var handler: ((URLRequest, Data?) throws -> (Int, String, Data))?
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
                let (status, contentType, payload) = try Self.handler?(request, body) ?? (204, "application/json", Data())
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": contentType]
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

    private final class LockedList<Element: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Element] = []
        func append(_ item: Element) {
            lock.lock(); defer { lock.unlock() }
            items.append(item)
        }
        var count: Int {
            lock.lock(); defer { lock.unlock() }
            return items.count
        }
        var all: [Element] {
            lock.lock(); defer { lock.unlock() }
            return items
        }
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

    private let vodPlaylist = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-TARGETDURATION:4
    #EXT-X-MEDIA-SEQUENCE:0
    #EXT-X-PLAYLIST-TYPE:VOD
    #EXT-X-MAP:URI="init.mp4"
    #EXTINF:3.000000,
    seg_00000.m4s
    #EXT-X-ENDLIST
    """

    private let eventPlaylist = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-TARGETDURATION:4
    #EXT-X-MEDIA-SEQUENCE:0
    #EXT-X-PLAYLIST-TYPE:EVENT
    #EXT-X-MAP:URI="init.mp4"
    #EXTINF:3.000000,
    seg_00000.m4s
    """

    private let masterPlaylist = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-STREAM-INF:BANDWIDTH=8000000,CODECS="hvc1.1.6.L120.90,ec-3"
    index.m3u8
    """

    private func decodeStartPositionMS(_ body: Data?) -> Int64? {
        guard let body,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let value = json["start_position_ms"] as? NSNumber else {
            return nil
        }
        return value.int64Value
    }

    private func waitUntil(condition: @escaping () -> Bool) async {
        for _ in 0 ..< 40 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("HLSPlaylistProbe distinguishes VOD, finished, master, and growing EVENT playlists")
    func playlistProbe() {
        #expect(HLSPlaylistProbe.isVOD(vodPlaylist))
        #expect(!HLSPlaylistProbe.isVOD(eventPlaylist))
        #expect(HLSPlaylistProbe.isVOD("#EXTM3U\n#EXT-X-PLAYLIST-TYPE:EVENT\n#EXT-X-ENDLIST\n"))
        #expect(HLSPlaylistProbe.isMaster(masterPlaylist))
        #expect(!HLSPlaylistProbe.isMaster(vodPlaylist))
        #expect(HLSPlaylistProbe.firstVariantURI(inMasterPlaylist: masterPlaylist) == "index.m3u8")
    }

    @Test("Direct play negotiates once and seeks to the saved or explicit position")
    func directPlay() async throws {
        let client = await makeClient()
        let count = LockedList<Int>()
        NegotiationMockProtocol.handler = { _, _ in
            count.append(1)
            return (200, "application/json", planJSON(sessionID: "direct-1", mode: "direct", resumeMS: 120_000))
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(count.count == 1)
        #expect(result.plan.mode == "direct")
        #expect(result.plan.sessionID == "direct-1")
        #expect(result.resumeMS == 120_000)
        #expect(result.streamOffsetSeconds == 0)
        #expect(result.startSeconds(requestedStartMS: nil) == 120.0)
        #expect(result.engineStartPosition(requestedStartMS: nil) == 120.0)
        // Explicit 0 (Start Over) always beats saved resume position.
        #expect(result.startSeconds(requestedStartMS: 0) == nil)
        #expect(result.engineStartPosition(requestedStartMS: 0) == nil)
        // Explicit resume position beats server resume position.
        #expect(result.startSeconds(requestedStartMS: 45_000) == 45.0)
        #expect(result.engineStartPosition(requestedStartMS: 45_000) == 45.0)
    }

    @Test("Resumed VOD remux re-negotiates from 0:00, verifies VOD without Bearer auth, and stops initial session")
    func remuxVODResumed() async throws {
        let client = await makeClient()
        let starts = LockedList<Int64?>()
        let calls = LockedList<String>()
        let streamHadAuth = LockedList<Bool>()
        NegotiationMockProtocol.handler = { req, body in
            let method = req.httpMethod ?? ""
            let path = req.url?.path ?? ""
            calls.append("\(method) \(path)")
            if method == "POST" {
                starts.append(decodeStartPositionMS(body))
                if starts.count == 1 {
                    return (200, "application/json", planJSON(sessionID: "remux-preseek", mode: "remux", resumeMS: 120_000))
                }
                return (200, "application/json", planJSON(sessionID: "remux-full", mode: "remux", resumeMS: 0))
            }
            if method == "GET", path == "/stream/hls/remux-full/index.m3u8" {
                streamHadAuth.append(req.value(forHTTPHeaderField: "Authorization") != nil)
                return (200, "application/vnd.apple.mpegurl", Data(vodPlaylist.utf8))
            }
            return (204, "application/json", Data())
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(starts.all == [nil, 0])
        #expect(streamHadAuth.all == [false])
        #expect(result.plan.mode == "remux")
        #expect(result.plan.sessionID == "remux-full")
        #expect(result.plan.resumePositionMS == 0)
        #expect(result.resumeMS == 120_000)
        #expect(result.streamOffsetSeconds == 0)
        #expect(result.startSeconds(requestedStartMS: nil) == 120.0)
        #expect(result.engineStartPosition(requestedStartMS: nil) == 120.0)

        await waitUntil { calls.all.contains("DELETE /api/v1/playback/sessions/remux-preseek") }
        #expect(calls.all.contains("DELETE /api/v1/playback/sessions/remux-preseek"))
    }

    @Test("Resumed VOD remux follows master.m3u8 to its media playlist")
    func remuxVODMasterPlaylist() async throws {
        let client = await makeClient()
        let starts = LockedList<Int64?>()
        let fetchedPaths = LockedList<String>()
        NegotiationMockProtocol.handler = { req, body in
            let method = req.httpMethod ?? ""
            let path = req.url?.path ?? ""
            if method == "POST" {
                starts.append(decodeStartPositionMS(body))
                if starts.count == 1 {
                    return (200, "application/json", planJSON(
                        sessionID: "atmos-1", mode: "remux", resumeMS: 60_000,
                        streamURL: "/stream/hls/atmos-1/master.m3u8"
                    ))
                }
                return (200, "application/json", planJSON(
                    sessionID: "atmos-2", mode: "remux", resumeMS: 0,
                    streamURL: "/stream/hls/atmos-2/master.m3u8"
                ))
            }
            if method == "GET" {
                fetchedPaths.append(path)
                if path == "/stream/hls/atmos-2/master.m3u8" {
                    return (200, "application/vnd.apple.mpegurl", Data(masterPlaylist.utf8))
                }
                if path == "/stream/hls/atmos-2/index.m3u8" {
                    return (200, "application/vnd.apple.mpegurl", Data(vodPlaylist.utf8))
                }
            }
            return (204, "application/json", Data())
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(fetchedPaths.all == ["/stream/hls/atmos-2/master.m3u8", "/stream/hls/atmos-2/index.m3u8"])
        #expect(result.plan.sessionID == "atmos-2")
        #expect(result.streamOffsetSeconds == 0)
        #expect(result.engineStartPosition(requestedStartMS: nil) == 60.0)
    }

    @Test("EVENT-fallback remux stops the 0:00 session and returns pre-seeked plan with streamOffsetSeconds")
    func remuxEventFallback() async throws {
        let client = await makeClient()
        let starts = LockedList<Int64?>()
        let calls = LockedList<String>()
        NegotiationMockProtocol.handler = { req, body in
            let method = req.httpMethod ?? ""
            let path = req.url?.path ?? ""
            calls.append("\(method) \(path)")
            if method == "POST" {
                let start = decodeStartPositionMS(body)
                starts.append(start)
                switch starts.count {
                case 1:
                    return (200, "application/json", planJSON(sessionID: "ev-1", mode: "remux", resumeMS: 180_000))
                case 2:
                    return (200, "application/json", planJSON(sessionID: "ev-top", mode: "remux", resumeMS: 0))
                default:
                    return (200, "application/json", planJSON(sessionID: "ev-resumed", mode: "remux", resumeMS: 178_000))
                }
            }
            if method == "GET", path == "/stream/hls/ev-top/index.m3u8" {
                return (200, "application/vnd.apple.mpegurl", Data(eventPlaylist.utf8))
            }
            return (204, "application/json", Data())
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(starts.all == [nil, 0, 180_000])
        #expect(calls.all.contains("DELETE /api/v1/playback/sessions/ev-top"))
        #expect(result.plan.sessionID == "ev-resumed")
        #expect(result.resumeMS == 178_000)
        #expect(result.streamOffsetSeconds == 178.0)
        // Server pre-seeked the EVENT stream, so AetherEngine starts at local 0:00 (nil).
        #expect(result.engineStartPosition(requestedStartMS: nil) == nil)
        #expect(result.startSeconds(requestedStartMS: nil) == 178.0)
    }

    @Test("Remux started from the top or sub-second resume negotiates once")
    func remuxFromTopOrSubSecond() async throws {
        let client = await makeClient()
        let calls = LockedList<Int>()
        NegotiationMockProtocol.handler = { _, _ in
            calls.append(1)
            return (200, "application/json", planJSON(sessionID: "remux-top", mode: "remux", resumeMS: 800))
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(calls.count == 1)
        #expect(result.plan.sessionID == "remux-top")
        #expect(result.streamOffsetSeconds == 0)
        #expect(result.startSeconds(requestedStartMS: nil) == nil)
        #expect(result.engineStartPosition(requestedStartMS: nil) == nil)
    }

    @Test("Resumed transcode re-negotiates from 0:00 without playlist probe and stops initial session")
    func transcodeResumed() async throws {
        let client = await makeClient()
        let starts = LockedList<Int64?>()
        let calls = LockedList<String>()
        NegotiationMockProtocol.handler = { req, body in
            let method = req.httpMethod ?? ""
            let path = req.url?.path ?? ""
            calls.append("\(method) \(path)")
            if method == "POST" {
                starts.append(decodeStartPositionMS(body))
                if starts.count == 1 {
                    return (200, "application/json", planJSON(sessionID: "tx-1", mode: "transcode", resumeMS: 900_000))
                }
                return (200, "application/json", planJSON(sessionID: "tx-2", mode: "transcode", resumeMS: 0))
            }
            return (204, "application/json", Data())
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(starts.all == [nil, 0])
        #expect(!calls.all.contains { $0.hasPrefix("GET ") })
        #expect(result.plan.mode == "transcode")
        #expect(result.plan.sessionID == "tx-2")
        #expect(result.resumeMS == 900_000)
        #expect(result.streamOffsetSeconds == 0)
        #expect(result.startSeconds(requestedStartMS: nil) == 900.0)
        #expect(result.engineStartPosition(requestedStartMS: nil) == 900.0)

        await waitUntil { calls.all.contains("DELETE /api/v1/playback/sessions/tx-1") }
        #expect(calls.all.contains("DELETE /api/v1/playback/sessions/tx-1"))
    }

    @Test("HLS stream with unknown duration keeps pre-seeked stream with streamOffsetSeconds")
    func unknownDurationHLS() async throws {
        let client = await makeClient()
        let calls = LockedList<Int>()
        NegotiationMockProtocol.handler = { _, _ in
            calls.append(1)
            return (200, "application/json", planJSON(sessionID: "remux-nodur", mode: "remux", resumeMS: 300_000, durationMS: 0))
        }

        let result = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        #expect(calls.count == 1)
        #expect(result.plan.sessionID == "remux-nodur")
        #expect(result.streamOffsetSeconds == 300.0)
        #expect(result.startSeconds(requestedStartMS: nil) == 300.0)
        // Server pre-seeked the HLS stream, so AetherEngine must not seek a second time.
        #expect(result.engineStartPosition(requestedStartMS: nil) == nil)
    }

    @Test("Failed follow-up negotiation stops the initial server session")
    func followUpFailureCleansUpInitialSession() async {
        let client = await makeClient()
        let calls = LockedList<String>()
        NegotiationMockProtocol.handler = { req, _ in
            let method = req.httpMethod ?? ""
            let path = req.url?.path ?? ""
            calls.append("\(method) \(path)")
            if method == "POST", calls.count == 1 {
                return (200, "application/json", planJSON(sessionID: "remux-stale", mode: "remux", resumeMS: 90_000))
            }
            if method == "POST" {
                return (503, "application/json", Data(#"{"detail":"server is busy; try again shortly"}"#.utf8))
            }
            return (204, "application/json", Data())
        }

        do {
            _ = try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
            Issue.record("Expected follow-up negotiation failure to throw")
        } catch {
            // Expected.
        }

        await waitUntil { calls.all.contains("DELETE /api/v1/playback/sessions/remux-stale") }
        #expect(calls.all.contains("DELETE /api/v1/playback/sessions/remux-stale"))
    }

    @Test("Cancelling during remux playlist probe stops the 0:00 session and throws CancellationError")
    func cancellationDuringPlaylistProbeCleansUpSession() async {
        final class TaskBox: @unchecked Sendable {
            private let lock = NSLock()
            private var task: Task<TitleClockPlan, Error>?
            func set(_ task: Task<TitleClockPlan, Error>) {
                lock.lock(); defer { lock.unlock() }
                self.task = task
            }
            func cancel() {
                lock.lock()
                let t = task
                lock.unlock()
                t?.cancel()
            }
        }

        let client = await makeClient()
        let calls = LockedList<String>()
        let posts = LockedList<Int>()
        let box = TaskBox()
        NegotiationMockProtocol.handler = { req, _ in
            let method = req.httpMethod ?? ""
            let path = req.url?.path ?? ""
            calls.append("\(method) \(path)")
            if method == "POST" {
                posts.append(1)
                if posts.count == 1 {
                    return (200, "application/json", planJSON(sessionID: "remux-init", mode: "remux", resumeMS: 120_000))
                }
                return (200, "application/json", planJSON(sessionID: "remux-probe", mode: "remux", resumeMS: 0))
            }
            if method == "GET", path == "/stream/hls/remux-probe/index.m3u8" {
                box.cancel()
                throw URLError(.cancelled)
            }
            return (204, "application/json", Data())
        }

        let task = Task {
            try await client.negotiateOnTitleClock(itemID: "item-1", capabilities: ClientCapabilities())
        }
        box.set(task)

        do {
            _ = try await task.value
            Issue.record("Expected CancellationError when cancelled during playlist probe")
        } catch is CancellationError {
            // Expected.
        } catch {
            Issue.record("Expected CancellationError, got \(error)")
        }

        await waitUntil { calls.all.contains("DELETE /api/v1/playback/sessions/remux-probe") }
        #expect(calls.all.contains("DELETE /api/v1/playback/sessions/remux-probe"))
        #expect(posts.count == 2)
    }
}
