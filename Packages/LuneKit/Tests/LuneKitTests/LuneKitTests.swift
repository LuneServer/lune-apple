import Foundation
import Testing
@testable import LuneKit

// MARK: - Mock URLProtocol for deterministic offline networking tests

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockSessionConfiguration() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return config
}

// MARK: - 1. RFC 3339 Date Decoding Tests

@Suite("DateCoding")
struct DateCodingTests {
    @Test("Decodes RFC 3339 with fractional seconds, without fractional seconds, and timezone offset")
    func rfc3339Variants() throws {
        struct Payload: Decodable {
            let fractional: Date
            let whole: Date
            let offset: Date
        }

        let json = """
        {
          "fractional": "2026-11-26T20:24:41.123456Z",
          "whole": "2026-11-26T20:24:41Z",
          "offset": "2026-11-26T22:24:41+02:00"
        }
        """
        let decoded = try LuneDateCoding.makeDecoder().decode(Payload.self, from: Data(json.utf8))
        #expect(abs(decoded.whole.timeIntervalSince(decoded.offset)) < 0.001)
        #expect(decoded.fractional.timeIntervalSince(decoded.whole) > 0.12)
        #expect(decoded.fractional.timeIntervalSince(decoded.whole) < 0.13)
    }
}

// MARK: - 2. DTO Decoding Tests

@Suite("DTO Decoding")
struct DTODecodingTests {
    @Test("Decodes SystemInfo, UserDTO, MediaItemDetailDTO, and PlaybackPlan from Go wire JSON")
    func decodeCoreDTOs() throws {
        let decoder = LuneDateCoding.makeDecoder()

        let sysJSON = """
        {
          "brand": "Lune",
          "tagline": "Your universe. Your media.",
          "version": "1.2.0",
          "edge_mode": "acme",
          "public_url": "https://lune.example.com",
          "setup_required": false,
          "requests_enabled": true,
          "auth_methods": ["password", "device_code"]
        }
        """
        let sys = try decoder.decode(SystemInfo.self, from: Data(sysJSON.utf8))
        #expect(sys.brand == "Lune")
        #expect(sys.requestsEnabled == true)
        #expect(sys.canonicalPairingOrigin(fallback: URL(string: "http://192.168.1.50:5863")!).absoluteString == "https://lune.example.com")

        let planJSON = """
        {
          "session_id": "sess-1",
          "item_id": "item-42",
          "mode": "remux",
          "reason": "mkv container remuxed to fMP4 HLS",
          "video_copy": true,
          "audio_copy": false,
          "hw_accel": "videotoolbox",
          "stream_url": "/stream/hls/tok123/index.m3u8",
          "mime_type": "application/vnd.apple.mpegurl",
          "audio_tracks": [
            {"index": 1, "codec": "eac3", "language": "ja", "title": "Japanese 5.1", "channels": 6, "channel_layout": "5.1", "default": true}
          ],
          "subtitles": [
            {"index": 0, "language": "en", "label": "English (Full)", "format": "ass", "source": "embedded", "forced": false, "requires_burn_in": false, "stream_index": 2, "url": "/stream/sub/tok123/embedded-2.vtt"}
          ],
          "selected_audio_index": 1,
          "selected_subtitle_index": 0,
          "chapters": [
            {"index": 0, "title": "OP", "start_ms": 90000, "end_ms": 180000, "kind": "intro"}
          ],
          "transcode_enabled": true,
          "resume_position_ms": 45000,
          "duration_ms": 1440000,
          "expires_at": "2026-11-27T02:24:41.500Z"
        }
        """
        let plan = try decoder.decode(PlaybackPlan.self, from: Data(planJSON.utf8))
        #expect(plan.mode == "remux")
        #expect(plan.modeLabel == "Direct Stream · Audio Transcode")
        #expect(plan.audioTracks.count == 1)
        #expect(plan.audioTracks[0].isDefault == true)
        #expect(plan.subtitles[0].streamIndex == 2)
        #expect(plan.chapters[0].isSkippable == true)
        #expect(plan.chapters[0].skipLabel == "Skip Intro")
        #expect(plan.chapters[0].thumbnailURL == nil)
        // No `segments` key (older server): falls back to the skippable chapters.
        #expect(plan.segments == [SkipSegment(kind: "intro", startMS: 90000, endMS: 180000, source: "chapter")])
    }

    @Test("Decodes ChapterInfo with and without thumbnail_url")
    func decodeChapterThumbnailURL() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let json = """
        [
          {
            "index": 0,
            "title": "Opening",
            "start_ms": 0,
            "end_ms": 90000,
            "kind": "intro",
            "thumbnail_url": "/api/v1/items/item-42/artwork/chapters/0"
          },
          {
            "index": 1,
            "title": "Part A",
            "start_ms": 90000,
            "end_ms": 720000,
            "kind": "chapter"
          }
        ]
        """
        let chapters = try decoder.decode([ChapterInfo].self, from: Data(json.utf8))
        #expect(chapters.count == 2)
        #expect(chapters[0].thumbnailURL == "/api/v1/items/item-42/artwork/chapters/0")
        #expect(chapters[1].thumbnailURL == nil)
    }
}

// MARK: - 3. LuneAPIError Parsing Tests

@Suite("LuneAPIError")
struct LuneAPIErrorTests {
    @Test("Parses RFC 9457 Problem Details, X-Lune-TOTP-Required, Retry-After, and Device Poll statuses")
    func parseErrors() {
        let url = URL(string: "https://lune.example.com/api/v1/auth/login")!

        // 1. TOTP Required
        let totpResp = HTTPURLResponse(
            url: url,
            statusCode: 401,
            httpVersion: "HTTP/1.1",
            headerFields: ["X-Lune-TOTP-Required": "true"]
        )!
        let totpBody = Data(#"{"status":401,"title":"Unauthorized","detail":"two-factor authentication code required"}"#.utf8)
        let totpErr = LuneAPIError.from(response: totpResp, data: totpBody)
        #expect(totpErr.isTOTPRequired == true)
        #expect(totpErr.httpStatus == 401)
        #expect(totpErr.errorDescription == "Type the code from your authenticator app.")

        // 2. Rate limited with Retry-After
        let rateResp = HTTPURLResponse(
            url: url,
            statusCode: 429,
            httpVersion: "HTTP/1.1",
            headerFields: ["Retry-After": "45"]
        )!
        let rateBody = Data(#"{"status":429,"detail":"too many login attempts"}"#.utf8)
        let rateErr = LuneAPIError.from(response: rateResp, data: rateBody)
        #expect(rateErr.httpStatus == 429)
        #expect(rateErr.retryAfter == 45)

        // 3. Device poll 428 / 410 / 403
        let pendingResp = HTTPURLResponse(url: url, statusCode: 428, httpVersion: nil, headerFields: nil)!
        #expect(LuneAPIError.from(response: pendingResp, data: Data(#"{"detail":"authorization_pending"}"#.utf8), isDeviceTokenPoll: true) == .devicePending)

        let expiredResp = HTTPURLResponse(url: url, statusCode: 410, httpVersion: nil, headerFields: nil)!
        #expect(LuneAPIError.from(response: expiredResp, data: Data(#"{"detail":"expired_token"}"#.utf8), isDeviceTokenPoll: true) == .deviceExpired)

        let deniedResp = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!
        #expect(LuneAPIError.from(response: deniedResp, data: Data(#"{"detail":"access_denied"}"#.utf8), isDeviceTokenPoll: true) == .deviceDenied)

        // 4. TOTP enrollment gate 403
        let gateResp = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!
        let gateBody = Data(#"{"status":403,"detail":"two-factor authentication setup is required before accessing this server"}"#.utf8)
        if case .totpEnrollmentRequired = LuneAPIError.from(response: gateResp, data: gateBody) {
            // expected
        } else {
            Issue.record("Expected .totpEnrollmentRequired")
        }
    }
}

// MARK: - 4. WebVTTParser Tests

@Suite("WebVTTParser")
struct WebVTTParserTests {
    @Test("Parses timestamps, styling spans, HTML entities, and active cues")
    func parseVTT() {
        let vtt = """
        WEBVTT

        NOTE Ignore this comment block

        1
        00:01:02.500 --> 00:01:05.000 align:middle
        <i>Hello</i> &amp; <b>world</b>!

        00:05.250 --> 00:08.750
        <v Speaker><u>Underlined</u> line</v>
        Second line
        """

        let cues = WebVTTParser.parse(vtt)
        #expect(cues.count == 2)

        // Sorted by start time: 5.25s comes first
        #expect(abs(cues[0].startTime - 5.25) < 0.001)
        #expect(abs(cues[0].endTime - 8.75) < 0.001)
        #expect(cues[0].plainText == "Underlined line\nSecond line")
        #expect(cues[0].spans.first?.isUnderlined == true)

        #expect(abs(cues[1].startTime - 62.5) < 0.001)
        #expect(cues[1].plainText == "Hello & world!")
        #expect(cues[1].spans.contains(where: { $0.text == "Hello" && $0.isItalic }))
        #expect(cues[1].spans.contains(where: { $0.text == "world" && $0.isBold }))

        let activeAt63 = WebVTTParser.activeCues(in: cues, at: 63.0)
        #expect(activeAt63.count == 1)
        #expect(activeAt63[0].plainText == "Hello & world!")
    }
}

// MARK: - 5. combine_next_up Deduplication Tests

@Suite("CombineNextUp")
struct CombineNextUpTests {
    @Test("Deduplicates by item ID and (library_id, series_title) and sorts descending by last_played_at")
    func combineAndDeduplicate() {
        let now = Date()
        let t1 = now.addingTimeInterval(-60)
        let t2 = now.addingTimeInterval(-120)
        let t3 = now.addingTimeInterval(-30)

        let ep1 = MediaItemSummaryDTO(
            id: "ep-1",
            libraryID: "lib-anime",
            kind: "episode",
            title: "Episode 1",
            seriesTitle: "Frieren",
            seasonNumber: 1,
            episodeNumber: 1,
            durationMS: 1440000,
            createdAt: t2
        )
        let ep2SameSeries = MediaItemSummaryDTO(
            id: "ep-2",
            libraryID: "lib-anime",
            kind: "episode",
            title: "Episode 2",
            seriesTitle: "Frieren",
            seasonNumber: 1,
            episodeNumber: 2,
            durationMS: 1440000,
            createdAt: t2
        )
        let movie = MediaItemSummaryDTO(
            id: "mov-1",
            libraryID: "lib-movies",
            kind: "movie",
            title: "Dune",
            durationMS: 9000000,
            createdAt: t2
        )
        let otherSeriesEp = MediaItemSummaryDTO(
            id: "ep-9",
            libraryID: "lib-shows",
            kind: "episode",
            title: "Severance S1E2",
            seriesTitle: "Severance",
            seasonNumber: 1,
            episodeNumber: 2,
            durationMS: 3000000,
            createdAt: t2
        )

        let continueItems = [
            ContinueWatchingItemDTO(
                item: ep1,
                progress: ProgressDTO(itemID: "ep-1", positionMS: 300000, durationMS: 1440000, completed: false, playCount: 0, lastPlayedAt: t1)
            ),
            ContinueWatchingItemDTO(
                item: movie,
                progress: ProgressDTO(itemID: "mov-1", positionMS: 100000, durationMS: 9000000, completed: false, playCount: 0, lastPlayedAt: t2)
            )
        ]

        let nextUpItems = [
            // Same series as ep1 in continue watching -> must be deduplicated
            NextUpItemDTO(item: ep2SameSeries, lastPlayedAt: t3),
            // Distinct series -> must be included and sorted first because t3 > t1 > t2
            NextUpItemDTO(item: otherSeriesEp, lastPlayedAt: t3)
        ]

        let merged = LuneClient.combineContinueWatching(continueItems, nextUp: nextUpItems)
        #expect(merged.map(\.id) == ["ep-9", "ep-1", "mov-1"])
        #expect(merged[0].isNextUp == true)
        #expect(merged[1].isNextUp == false)
    }
}

// MARK: - 6. LuneClient Single-Flight Refresh Coalescing Tests

@Suite("LuneClient Refresh Coalescing", .serialized)
struct LuneClientRefreshTests {
    @Test("A wrong current password is sent once and leaves the sign-in alone")
    func wrongPasswordDoesNotRefresh() async throws {
        let baseURL = URL(string: "https://lune.test")!
        let store = InMemoryTokenStore(
            credentials: StoredCredentials(
                serverURL: baseURL,
                sessionID: "sess-1",
                accessToken: "access-v1",
                refreshToken: "refresh-v1",
                expiresAt: Date().addingTimeInterval(600)
            )
        )
        let client = LuneClient(
            baseURL: baseURL,
            tokenStore: store,
            sessionConfiguration: makeMockSessionConfiguration()
        )
        _ = await client.loadStoredCredentials()

        final class Paths: @unchecked Sendable {
            private let lock = NSLock()
            private var paths: [String] = []
            func add(_ path: String) { lock.withLock { paths.append(path) } }
            var all: [String] { lock.withLock { paths } }
        }
        let paths = Paths()
        MockURLProtocol.handler = { request in
            let url = request.url!
            paths.add(url.path)
            let body = #"{"title":"Unauthorized","status":401,"detail":"invalid username or password"}"#
            let response = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }

        await #expect(throws: LuneClient.ChangePasswordError.wrongPassword) {
            try await client.changePassword(current: "wrong", new: "a-new-password")
        }
        #expect(paths.all == ["/api/v1/users/me/password"])
        #expect(try await store.load()?.accessToken == "access-v1")
    }

    @Test("Coalesces concurrent 401 responses into a single POST /api/v1/auth/refresh call")
    func coalescedRefresh() async throws {
        let baseURL = URL(string: "https://lune.test")!
        let store = InMemoryTokenStore(
            credentials: StoredCredentials(
                serverURL: baseURL,
                sessionID: "sess-1",
                accessToken: "expired-access",
                refreshToken: "refresh-v1",
                expiresAt: Date().addingTimeInterval(600)
            )
        )
        let client = LuneClient(
            baseURL: baseURL,
            tokenStore: store,
            sessionConfiguration: makeMockSessionConfiguration()
        )
        _ = await client.loadStoredCredentials()

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var refreshCalls = 0
            func incrementRefresh() {
                lock.lock()
                refreshCalls += 1
                lock.unlock()
            }
        }
        let counter = Counter()

        MockURLProtocol.handler = { request in
            let url = request.url!
            if url.path == "/api/v1/auth/refresh" {
                counter.incrementRefresh()
                // Small delay so concurrent 401s overlap on the in-flight refresh task
                Thread.sleep(forTimeInterval: 0.05)
                let body = """
                {
                  "user": {
                    "id": "u1",
                    "username": "dan",
                    "display_name": "Dan",
                    "role": "admin",
                    "all_libraries": true,
                    "can_request": true,
                    "auto_approve_requests": true,
                    "totp_enabled": false,
                    "totp_required": false,
                    "preferences": {
                      "subtitles_enabled": false,
                      "autoplay_next": true,
                      "combine_next_up": true
                    }
                  },
                  "session_id": "sess-1",
                  "access_token": "fresh-access-v2",
                  "refresh_token": "refresh-v2",
                  "expires_at": "2099-01-01T00:00:00Z"
                }
                """
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(body.utf8))
            }

            if url.path == "/api/v1/libraries" {
                let auth = request.value(forHTTPHeaderField: "Authorization")
                if auth == "Bearer fresh-access-v2" {
                    let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data(#"{"libraries":[]}"#.utf8))
                } else {
                    let resp = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
                    return (resp, Data(#"{"status":401,"detail":"token expired"}"#.utf8))
                }
            }

            let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }

        async let r1 = client.libraries()
        async let r2 = client.libraries()
        async let r3 = client.libraries()
        let (libs1, libs2, libs3) = try await (r1, r2, r3)

        #expect(libs1.isEmpty && libs2.isEmpty && libs3.isEmpty)
        #expect(counter.refreshCalls == 1)

        let updatedCreds = await store.load()
        #expect(updatedCreds?.accessToken == "fresh-access-v2")
        #expect(updatedCreds?.refreshToken == "refresh-v2")
    }

    @Test("Streams WebVTT subtitle cue blocks incrementally and forwards start offset query")
    func streamSubtitleCues() async throws {
        let baseURL = URL(string: "https://lune.test")!
        let client = LuneClient(
            baseURL: baseURL,
            tokenStore: InMemoryTokenStore(),
            sessionConfiguration: makeMockSessionConfiguration()
        )

        let vttPayload = """
        WEBVTT

        00:05:01.000 --> 00:05:03.500
        First line

        00:05:04.000 --> 00:05:06.250
        <i>Second</i> line
        """

        MockURLProtocol.handler = { request in
            let url = request.url!
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let startParam = components?.queryItems?.first(where: { $0.name == "start" })?.value
            #expect(url.path == "/stream/sub/tok/embedded-2.vtt")
            #expect(startParam == "300")
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/vtt"])!
            return (resp, Data(vttPayload.utf8))
        }

        let stream = try await client.streamSubtitleCues(path: "/stream/sub/tok/embedded-2.vtt", startOffsetSec: 300)
        var collected: [WebVTTCue] = []
        for try await batch in stream {
            collected.append(contentsOf: batch)
        }

        #expect(collected.count == 2)
        #expect(collected[0].plainText == "First line")
        #expect(abs(collected[0].startTime - 301.0) < 0.001)
        #expect(collected[1].plainText == "Second line")
        #expect(collected[1].spans.first?.isItalic == true)
    }

    @Test("AetherEngine capabilities advertise client-side audio selection and lossless bridge defaults on")
    @MainActor
    func aetherCapabilitiesAndAudioBridgePreference() async throws {
        let caps = await AppleTVCapabilities.probeForAether(clientName: "Lune Test")
        #expect(caps.supportsClientAudioSelection == true)
        #expect(caps.audioStreamIndex == nil)

        let encoded = try JSONEncoder().encode(caps)
        let json = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        #expect(json?["supports_client_audio_selection"] as? Bool == true)

        let defaults = UserDefaults.standard
        let prior = defaults.object(forKey: AudioBridgePreference.userDefaultsKey)
        defer {
            if let prior {
                defaults.set(prior, forKey: AudioBridgePreference.userDefaultsKey)
            } else {
                defaults.removeObject(forKey: AudioBridgePreference.userDefaultsKey)
            }
        }
        defaults.removeObject(forKey: AudioBridgePreference.userDefaultsKey)
        #expect(AudioBridgePreference.current == .lossless)
        #expect(AudioBridgePreference.isLosslessEnabled == true)

        AudioBridgePreference.isLosslessEnabled = false
        #expect(AudioBridgePreference.current == .surroundCompat)
        AudioBridgePreference.isLosslessEnabled = true
        #expect(AudioBridgePreference.current == .lossless)

        let atmosJSON = Data(#"{"index":1,"codec":"eac3","channels":6,"is_atmos":true}"#.utf8)
        let atmosTrack = try JSONDecoder().decode(AudioTrackDTO.self, from: atmosJSON)
        #expect(atmosTrack.isAtmos == true)

        let plainJSON = Data(#"{"index":2,"codec":"eac3","channels":6}"#.utf8)
        let plainTrack = try JSONDecoder().decode(AudioTrackDTO.self, from: plainJSON)
        #expect(plainTrack.isAtmos == nil)
    }
}
