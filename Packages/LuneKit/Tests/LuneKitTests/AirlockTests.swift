import Foundation
import Testing
@testable import LuneKit

// MARK: - Mock networking

private final class AirlockMockURLProtocol: URLProtocol, @unchecked Sendable {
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

private func mockConfiguration() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [AirlockMockURLProtocol.self]
    return config
}

private func bodyData(_ request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let read = stream.read(&buffer, maxLength: buffer.count)
        if read <= 0 { break }
        data.append(buffer, count: read)
    }
    return data
}

private func bodyJSON(_ request: URLRequest) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: bodyData(request))) as? [String: Any] ?? [:]
}

private func reply(_ request: URLRequest, _ status: Int, _ body: String, contentType: String = "application/json", headers: [String: String] = [:]) -> (HTTPURLResponse, Data) {
    let fields = headers.merging(["Content-Type": contentType]) { current, _ in current }
    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: fields)!
    return (response, Data(body.utf8))
}

/// Airlock's answer to an app token whose device was removed.
private func revoked410(_ request: URLRequest) -> (HTTPURLResponse, Data) {
    reply(request, 410, revokedBody, headers: [AirlockHeader.error: "device_revoked"])
}

/// Airlock's answer to a paired device still waiting for approval.
private func pending403(_ request: URLRequest) -> (HTTPURLResponse, Data) {
    reply(request, 403, #"{"error":"pending_approval","detail":"waiting for server admin approval"}"#, headers: [AirlockHeader.error: "pending_approval"])
}

/// A refused one-code sign-in: the stable code is in `X-Lune-Pair-Error`, `detail` is prose.
private func redeemRefusal(_ request: URLRequest, _ status: Int, _ code: String, _ detail: String) -> (HTTPURLResponse, Data) {
    reply(request, status, #"{"status":\#(status),"title":"Refused","detail":"\#(detail)"}"#, headers: [AirlockHeader.pairError: code])
}

/// What Airlock sends every device it doesn't admit.
private func stealth404(_ request: URLRequest) -> (HTTPURLResponse, Data) {
    reply(request, 404, "404 page not found\n", contentType: "text/plain; charset=utf-8")
}

/// Thread-safe request log + mutable server state for handlers.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var _flags: [String: Int] = [:]

    func record(_ request: URLRequest) {
        lock.withLock { _requests.append(request) }
    }

    var requests: [URLRequest] { lock.withLock { _requests } }

    func requests(path: String) -> [URLRequest] {
        requests.filter { $0.url?.path == path }
    }

    func bump(_ key: String) -> Int {
        lock.withLock {
            _flags[key, default: 0] += 1
            return _flags[key]!
        }
    }

    func set(_ key: String, _ value: Int) { lock.withLock { _flags[key] = value } }
    func get(_ key: String) -> Int { lock.withLock { _flags[key, default: 0] } }
}

private let remote = URL(string: "https://lune.example.com")!
private let airlockToken = "airlock-token-abc123"

private let systemInfoJSON = """
{"brand":"Lune","tagline":"","version":"1.2.0","edge_mode":"acme","public_url":"https://lune.example.com","setup_required":false,"requests_enabled":false,"auth_methods":["password","device_code"]}
"""

private let userJSON = """
{"id":"u1","username":"gran","display_name":"Gran","role":"user","all_libraries":true,"can_request":false,"auto_approve_requests":false,"totp_enabled":false,"totp_required":false,"preferences":{"subtitles_enabled":false,"autoplay_next":true,"combine_next_up":true}}
"""

private let tokenJSON = """
{"user":\(userJSON),"session_id":"sess-1","access_token":"access-1","refresh_token":"refresh-1","expires_at":"2099-01-01T00:00:00Z"}
"""

private let meJSON = """
{"user":\(userJSON),"session":{"id":"sess-1","client_kind":"app","client_name":"Apple TV","ip_address":"203.0.113.9","last_seen_at":"2026-12-01T00:00:00Z","expires_at":"2099-01-01T00:00:00Z","current":true}}
"""

private func pairedCredential(pending: Bool = false, code: String? = nil) -> AirlockCredential {
    AirlockCredential(serverURL: remote, deviceID: "dev-1", deviceToken: airlockToken, label: "Living Room Apple TV", pending: pending, pendingSignInCode: code)
}

private func signedInCredentials() -> StoredCredentials {
    StoredCredentials(serverURL: remote, sessionID: "sess-1", accessToken: "access-1", refreshToken: "refresh-1", expiresAt: Date().addingTimeInterval(3600))
}

private func waitUntil(timeout: Double = 3, _ condition: @escaping @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

// MARK: - Pure rules & DTOs

@Suite("Airlock pairing code & DTOs")
struct AirlockModelTests {
    @Test("Normalises like the server: case-insensitive, ignores spaces, dashes and punctuation")
    func normalize() {
        #expect(AirlockPairingCode.normalize("abcd-efgh") == "ABCDEFGH")
        #expect(AirlockPairingCode.normalize("  ab cd\tef gh \n") == "ABCDEFGH")
        #expect(AirlockPairingCode.normalize("AbCd—eFg.H") == "ABCDEFGH")
        #expect(AirlockPairingCode.normalize("k7m2 p9q3") == "K7M2P9Q3")
        #expect(AirlockPairingCode.normalize("ÄBCD-EFGH") == "BCDEFGH")
        #expect(AirlockPairingCode.normalize("") == "")
        #expect(AirlockPairingCode.formatted("abcdefgh") == "ABCD-EFGH")
        #expect(AirlockPairingCode.formatted("abc") == "ABC")
        #expect(AirlockPairingCode.isComplete("abcd efgh"))
        #expect(!AirlockPairingCode.isComplete("abcd-efg"))
    }

    @Test("Credentials are keyed by origin: case, default port and path don't matter")
    func originKeying() {
        #expect(AirlockCredential.origin(of: URL(string: "https://Lune.Example.com:443/web/")!).absoluteString == "https://lune.example.com")
        #expect(AirlockCredential.origin(of: URL(string: "http://192.168.1.50:5863")!).absoluteString == "http://192.168.1.50:5863")
        #expect(KeychainTokenStore.airlockAccount(for: URL(string: "https://lune.example.com/")!) == "airlock_device:https://lune.example.com")
    }

    @Test("Decodes Airlock's pair reply, pending and admitted")
    func decodePairResponse() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let pending = try decoder.decode(AirlockPairResponse.self, from: Data("""
        {"device_id":"d1","device_token":"t1","label":"Living Room Apple TV","pending":true,"message":"Device paired — waiting for server admin approval."}
        """.utf8))
        #expect(pending.deviceID == "d1")
        #expect(pending.deviceToken == "t1")
        #expect(pending.pending)
        #expect(pending.message?.hasPrefix("Device paired") == true)

        let admitted = try decoder.decode(AirlockPairResponse.self, from: Data("""
        {"device_id":"d2","device_token":"t2","label":"TV","pending":false}
        """.utf8))
        #expect(!admitted.pending)
        #expect(admitted.message == nil)
    }

    @Test("Encodes pair and redeem bodies with the server's field names")
    func encodeRequests() throws {
        let encoder = LuneDateCoding.makeEncoder()
        let pair = try JSONSerialization.jsonObject(with: encoder.encode(AirlockPairRequest(code: "ABCDEFGH", deviceName: "Living Room Apple TV"))) as? [String: String]
        #expect(pair == ["code": "ABCDEFGH", "device_name": "Living Room Apple TV"])

        let redeem = try JSONSerialization.jsonObject(with: encoder.encode(AirlockRedeemRequest(code: "ABCDEFGH", clientName: "Apple TV"))) as? [String: String]
        #expect(redeem == ["code": "ABCDEFGH", "client_kind": "app", "client_name": "Apple TV"])
    }

    @Test("Decodes the pair window and Airlock status")
    func decodeWindowAndStatus() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let window = try decoder.decode(AirlockPairWindow.self, from: Data("""
        {"code":"K7M2-P9Q3","pair_path":"/_airlock/pair/K7M2-P9Q3","expires_at":"2026-12-14T10:02:00Z"}
        """.utf8))
        #expect(window.code == "K7M2-P9Q3")
        #expect(window.pairPath == "/_airlock/pair/K7M2-P9Q3")

        let status = try decoder.decode(AirlockStatus.self, from: Data("""
        {"enabled":true,"active":true,"block_admin_routes":true,"require_admin_approval":true,"max_devices_per_user":8,"active_device_count":2,"pending_device_count":0,"active_pairing_windows":0}
        """.utf8))
        #expect(status.enabled && status.requireAdminApproval && status.maxDevicesPerUser == 8)
    }

    @Test("Maps Airlock's pending 403 and recognises its plain 404")
    func errorMapping() {
        let url = remote.appendingPathComponent("api/v1/libraries")
        let forbidden = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!
        let pendingHeader = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: [AirlockHeader.error: "pending_approval"])!
        #expect(LuneAPIError.from(response: pendingHeader, data: Data()) == .airlockPendingApproval, "the header alone is enough")
        let pending = LuneAPIError.from(response: forbidden, data: Data(#"{"error":"pending_approval","detail":"waiting for server admin approval"}"#.utf8))
        #expect(pending == .airlockPendingApproval, "falls back to the body's error field")
        #expect(pending.httpStatus == 403)

        let adminBlocked = LuneAPIError.from(response: forbidden, data: Data(#"{"status":403,"detail":"admin routes are disabled over Airlock"}"#.utf8))
        #expect(adminBlocked == .forbidden(detail: "admin routes are disabled over Airlock"))

        #expect(LuneAPIError.isPlainNotFound(status: 404, data: Data("404 page not found\n".utf8)))
        #expect(!LuneAPIError.isPlainNotFound(status: 404, data: Data(#"{"status":404,"title":"Not Found","detail":"item not found"}"#.utf8)))
        #expect(!LuneAPIError.isPlainNotFound(status: 500, data: Data("404 page not found".utf8)))
    }
}

@Suite("Airlock device_revoked and redeem mapping")
struct AirlockRevokedMappingTests {
    private let url = remote.appendingPathComponent("api/v1/libraries")

    private func response(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
    }

    @Test("410 + X-Lune-Airlock-Error: device_revoked is removal; a bare 410 and any 401 are not")
    func mapping() {
        let revoked = response(410, [AirlockHeader.error: "device_revoked"])
        #expect(LuneAPIError.isAirlockDeviceRevoked(revoked, data: nil))
        #expect(LuneAPIError.from(response: revoked, data: Data(revokedBody.utf8)) == .airlockDeviceRevoked)
        #expect(LuneAPIError.airlockDeviceRevoked.httpStatus == 410)
        // Body fallback when a proxy drops the header.
        #expect(LuneAPIError.isAirlockDeviceRevoked(response(410), data: Data(revokedBody.utf8)))

        // Lune's own stream authoriser answers a bare 410 with prose: not a removal.
        let streamGone = Data("stream access is no longer allowed\n".utf8)
        #expect(!LuneAPIError.isAirlockDeviceRevoked(response(410), data: streamGone))
        #expect(LuneAPIError.from(response: response(410), data: streamGone) != .airlockDeviceRevoked)

        // Airlock never answers a token holder with 401: a 401 is always Lune's session.
        let unauthorized = LuneAPIError.from(response: response(401), data: Data(revokedBody.utf8))
        #expect(unauthorized == .unauthorized(detail: "this device was removed from the server; pair it again"))
        #expect(unauthorized.httpStatus == 401)

        // The RFC 8628 poll maps a bare 410 to an expired code, but never Airlock's 410.
        #expect(LuneAPIError.from(response: revoked, data: Data(), isDeviceTokenPoll: true) == .airlockDeviceRevoked)
        #expect(LuneAPIError.from(response: response(410), data: Data(), isDeviceTokenPoll: true) == .deviceExpired)
    }

    @Test("Redeem refusals key on X-Lune-Pair-Error, never on the detail text")
    func redeemRefusals() {
        let invalid = LuneAPIError.from(
            response: response(400, [AirlockHeader.pairError: "pair_ticket_invalid"]),
            data: Data(#"{"status":400,"title":"Bad Request","detail":"That code has expired or was already used."}"#.utf8)
        )
        #expect(invalid == .airlockSignInRefused(.ticketInvalid, detail: "That code has expired or was already used."))
        #expect(invalid.httpStatus == 400)

        let wrongDevice = LuneAPIError.from(response: response(403, [AirlockHeader.pairError: "pair_ticket_wrong_device"]), data: Data(#"{"detail":"Different words entirely"}"#.utf8))
        #expect(wrongDevice == .airlockSignInRefused(.wrongDevice, detail: "Different words entirely"))

        let disabled = LuneAPIError.from(response: response(403, [AirlockHeader.pairError: "account_disabled"]), data: Data())
        if case .airlockSignInRefused(.accountDisabled, _) = disabled {} else { Issue.record("got \(disabled)") }
        #expect(disabled.errorDescription == AirlockSignInRefusal.accountDisabled.message)

        let future = LuneAPIError.from(response: response(409, [AirlockHeader.pairError: "something_new"]), data: Data())
        #expect(future.httpStatus == 409)

        // Without the header, the old detail strings mean nothing special.
        let legacy = LuneAPIError.from(response: response(400), data: Data(#"{"detail":"pair_ticket_invalid"}"#.utf8))
        if case .airlockSignInRefused = legacy { Issue.record("detail text must not be matched") }
    }

    @Test("Pairing copy: device limit keeps the code; wrong code mentions the 10-minute wait")
    func copy() {
        #expect(AirlockPairError.deviceLimitReached.errorDescription?.contains("try this code again") == true)
        #expect(AirlockPairError.codeRejected.errorDescription == "That code didn't work. Check the code. If you've tried several times, wait 10 minutes.")
    }
}

// MARK: - Client networking

/// Both networking suites share `AirlockMockURLProtocol.handler`, so they run one test at a time.
@Suite("Airlock networking", .serialized)
enum AirlockNetworkingTests {}

extension AirlockNetworkingTests {
    @Suite("Airlock client networking")
    struct ClientTests {
        @Test("Sends X-Lune-Airlock-Token on API calls, refresh, subtitles, SSE, artwork & /_airlock/device — never on /_airlock/pair, stream passes, or cross-origin")
        func headerInjection() async throws {
            let store = InMemoryTokenStore(credentials: signedInCredentials())
            await store.saveAirlockCredential(pairedCredential())
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            _ = await client.loadStoredCredentials()

            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                switch request.url!.path {
                case "/api/v1/libraries":
                    // First call: expired session, so the refresh must also pass Airlock.
                    if recorder.bump("libraries") == 1 {
                        return reply(request, 401, #"{"status":401,"detail":"token expired"}"#)
                    }
                    return reply(request, 200, #"{"libraries":[]}"#)
                case "/api/v1/auth/refresh":
                    return reply(request, 200, tokenJSON)
                case "/api/v1/subtitles/1.vtt", "/_airlock/s/dev-1.9999999999.mac/stream/sub/tok/1.vtt":
                    return reply(request, 200, "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHi\n", contentType: "text/vtt")
                case "/api/v1/airlock/status":
                    return reply(request, 200, #"{"enabled":true,"active":true,"require_admin_approval":false,"max_devices_per_user":8}"#)
                case "/api/v1/airlock/pair":
                    return reply(request, 201, #"{"code":"K7M2-P9Q3","pair_path":"/_airlock/pair/K7M2-P9Q3","expires_at":"2099-01-01T00:00:00Z"}"#)
                default:
                    return reply(request, 200, Data([0x89, 0x50]).base64EncodedString(), contentType: "image/png")
                }
            }
            defer { AirlockMockURLProtocol.handler = nil }

            _ = try await client.libraries()
            _ = try await client.fetchSubtitleVTT(path: "/api/v1/subtitles/1.vtt")
            _ = try await client.fetchSubtitleVTT(path: "/_airlock/s/dev-1.9999999999.mac/stream/sub/tok/1.vtt")
            _ = try await client.airlockStatus()
            _ = try await client.openAirlockPairingWindow(label: "TV")

            for request in recorder.requests {
                if request.url!.path.hasPrefix("/_airlock/s/") {
                    #expect(request.value(forHTTPHeaderField: AirlockHeader.token) == nil, "stream pass must not carry token")
                } else {
                    #expect(request.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken, "missing on \(request.url!.path)")
                }
            }
            #expect(recorder.requests(path: "/api/v1/auth/refresh").count == 1)
            #expect(recorder.requests(path: "/api/v1/airlock/status").count == 1)
            #expect(recorder.requests(path: "/api/v1/airlock/pair").count == 1)

            let events = try await client.makeEventsRequest(forceRefresh: false)
            #expect(events.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken)
            let together = try await client.makeTogetherEventsRequest(roomID: "room-1", forceRefresh: false)
            #expect(together.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken)

            // Artwork: the image pipeline has its own URLSession.
            let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("airlock-art-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: cacheDir) }
            let artwork = ArtworkLoader(client: client, diskDirectory: cacheDir, sessionConfiguration: mockConfiguration())
            _ = try await artwork.loadData(for: "/api/v1/items/1/artwork/poster")
            _ = try await artwork.loadData(for: "https://image.tmdb.org/t/p/w500/poster.jpg")

            let poster = try #require(recorder.requests(path: "/api/v1/items/1/artwork/poster").first)
            #expect(poster.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken)
            let tmdb = try #require(recorder.requests.first { $0.url?.host == "image.tmdb.org" })
            #expect(tmdb.value(forHTTPHeaderField: AirlockHeader.token) == nil)
            #expect(tmdb.value(forHTTPHeaderField: "Authorization") == nil)

            // Path & origin scoping: send on /_airlock/device, never on /_airlock/pair or stream passes.
            #expect(await client.airlockToken(for: remote.appendingPathComponent("_airlock/device")) == airlockToken)
            #expect(await client.airlockToken(for: remote.appendingPathComponent("_airlock/pair")) == nil)
            #expect(await client.airlockToken(for: remote.appendingPathComponent("_airlock/pair/K7M2-P9Q3")) == nil)
            #expect(await client.airlockToken(for: remote.appendingPathComponent("_airlock/s/dev.123.mac/stream/direct/1")) == nil)
            #expect(await client.airlockToken(for: URL(string: "https://image.tmdb.org/x")!) == nil)
            #expect(await client.airlockToken(for: URL(string: "http://lune.example.com/api")!) == nil, "scheme is part of the origin")
        }

        @Test("A LAN address with no credential sends no Airlock header")
        func lanSendsNoHeader() async throws {
            let lan = URL(string: "http://192.168.1.50:5863")!
            let store = InMemoryTokenStore()
            await store.saveAirlockCredential(pairedCredential()) // paired with the remote origin only
            let client = LuneClient(baseURL: lan, tokenStore: store, sessionConfiguration: mockConfiguration())
            await client.setBaseURL(lan)

            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                return reply(request, 200, systemInfoJSON)
            }
            defer { AirlockMockURLProtocol.handler = nil }

            _ = try await client.systemInfo()
            #expect(recorder.requests.first?.value(forHTTPHeaderField: AirlockHeader.token) == nil)
            #expect(await client.airlockCredential() == nil)

            // Switching back to the remote address picks its credential up again.
            await client.setBaseURL(remote)
            #expect(await client.airlockCredential()?.deviceToken == airlockToken)
        }

        @Test("Pairs with POST /_airlock/pair (JSON) and stores the token per server, with the code for sign-in")
        func pairSuccess() async throws {
            let store = InMemoryTokenStore()
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                return reply(request, 201, #"{"device_id":"dev-1","device_token":"airlock-token-abc123","label":"Living Room Apple TV","pending":false}"#)
            }
            defer { AirlockMockURLProtocol.handler = nil }

            let response = try await client.pairAirlockDevice(code: "k7m2-p9q3", deviceName: "Living Room Apple TV")
            #expect(response.deviceToken == airlockToken)

            let request = try #require(recorder.requests.first)
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://lune.example.com/_airlock/pair")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: AirlockHeader.token) == nil)
            let body = bodyJSON(request)
            #expect(body["code"] as? String == "K7M2P9Q3")
            #expect(body["device_name"] as? String == "Living Room Apple TV")

            let saved = try #require(await store.loadAirlockCredential(for: remote))
            #expect(saved.deviceToken == airlockToken)
            #expect(saved.deviceID == "dev-1")
            #expect(saved.pendingSignInCode == "K7M2P9Q3")
            #expect(!saved.pending)
        }

        @Test("Maps pairing failures: 404 bad code, 403 device limit, 503 storage")
        func pairFailures() async throws {
            let client = LuneClient(baseURL: remote, tokenStore: InMemoryTokenStore(), sessionConfiguration: mockConfiguration())
            defer { AirlockMockURLProtocol.handler = nil }

            AirlockMockURLProtocol.handler = { stealth404($0) }
            await #expect(throws: AirlockPairError.codeRejected) {
                try await client.pairAirlockDevice(code: "WRON-GCOD", deviceName: "TV")
            }

            AirlockMockURLProtocol.handler = { reply($0, 403, #"{"error":"maximum admitted devices reached"}"#) }
            await #expect(throws: AirlockPairError.deviceLimitReached) {
                try await client.pairAirlockDevice(code: "ABCD-EFGH", deviceName: "TV")
            }

            AirlockMockURLProtocol.handler = { reply($0, 503, "state storage unavailable\n", contentType: "text/plain") }
            await #expect(throws: AirlockPairError.serverUnavailable) {
                try await client.pairAirlockDevice(code: "ABCD-EFGH", deviceName: "TV")
            }
            #expect(await client.airlockCredential() == nil)
        }

        @Test("Redeems the pairing code for a session through Airlock, then forgets the code")
        func redeem() async throws {
            let store = InMemoryTokenStore()
            await store.saveAirlockCredential(pairedCredential(code: "K7M2P9Q3"))
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            await client.setBaseURL(remote)
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                return reply(request, 200, tokenJSON)
            }
            defer { AirlockMockURLProtocol.handler = nil }

            let token = try await client.redeemAirlockSignIn(code: "k7m2-p9q3", clientName: "Living Room Apple TV")
            #expect(token.user.username == "gran")

            let request = try #require(recorder.requests.first)
            #expect(request.url?.path == "/api/v1/auth/pair/redeem")
            #expect(request.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let body = bodyJSON(request)
            #expect(body["code"] as? String == "K7M2P9Q3")
            #expect(body["client_kind"] as? String == "app")
            #expect(body["client_name"] as? String == "Living Room Apple TV")

            #expect(await store.load()?.accessToken == "access-1")
            #expect(await store.loadAirlockCredential(for: remote)?.pendingSignInCode == nil)
            #expect(await store.loadAirlockCredential(for: remote)?.deviceToken == airlockToken)
        }

        @Test("Admission probe: 200 admitted, pending 403, plain 404 not admitted, offline throws")
        func admissionProbe() async throws {
            let store = InMemoryTokenStore()
            await store.saveAirlockCredential(pairedCredential(pending: true))
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            await client.setBaseURL(remote)
            defer { AirlockMockURLProtocol.handler = nil }

            AirlockMockURLProtocol.handler = { pending403($0) }
            #expect(try await client.checkAirlockAdmission() == .pendingApproval)

            AirlockMockURLProtocol.handler = { reply($0, 200, systemInfoJSON) }
            #expect(try await client.checkAirlockAdmission() == .admitted)
            #expect(await store.loadAirlockCredential(for: remote)?.pending == false)

            AirlockMockURLProtocol.handler = { stealth404($0) }
            #expect(try await client.checkAirlockAdmission() == .notAdmitted)

            AirlockMockURLProtocol.handler = { _ in throw URLError(.timedOut) }
            await #expect(throws: LuneAPIError.self) { try await client.checkAirlockAdmission() }
            #expect(await client.airlockCredential() != nil, "a timeout is never a removal")

            AirlockMockURLProtocol.handler = { revoked410($0) }
            #expect(try await client.checkAirlockAdmission() == .deviceRevoked)
            #expect(await client.airlockCredential() == nil)
            #expect(await waitUntil { await store.loadAirlockCredential(for: remote) == nil })
        }

        @Test("410 device_revoked: no token refresh, no sign-out, credential deleted, reported once")
        func deviceRevokedNeverRefreshes() async throws {
            let store = InMemoryTokenStore(credentials: signedInCredentials())
            await store.saveAirlockCredential(pairedCredential())
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            _ = await client.loadStoredCredentials()
            let recorder = Recorder()
            await client.setAirlockAdmissionLostHandler { hadCredential in
                _ = recorder.bump(hadCredential ? "lost-with-credential" : "lost-without")
            }
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                return revoked410(request)
            }
            defer { AirlockMockURLProtocol.handler = nil }

            async let a: LuneAPIError? = { do { _ = try await client.libraries(); return nil } catch let e as LuneAPIError { return e } catch { return nil } }()
            async let b = try? client.continueWatching()
            async let c = try? client.me()
            let (error, _, _) = await (a, b, c)
            #expect(error == .airlockDeviceRevoked)

            #expect(recorder.requests(path: "/api/v1/auth/refresh").isEmpty)
            #expect(recorder.requests(path: "/api/v1/system/info").isEmpty, "definitive: no 404-style probe")
            #expect(await client.airlockCredential() == nil)
            #expect(await waitUntil { await store.loadAirlockCredential(for: remote) == nil })
            #expect(await store.load()?.accessToken == "access-1", "the Lune session is not signed out")
            #expect(await waitUntil { recorder.get("lost-with-credential") == 1 })
            try await Task.sleep(for: .milliseconds(100))
            #expect(recorder.get("lost-with-credential") == 1)
        }

        @Test("Artwork and SSE treat 410 device_revoked as removal")
        func deviceRevokedArtworkAndStreams() async throws {
            let store = InMemoryTokenStore(credentials: signedInCredentials())
            await store.saveAirlockCredential(pairedCredential())
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            _ = await client.loadStoredCredentials()
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                return revoked410(request)
            }
            defer { AirlockMockURLProtocol.handler = nil }

            let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("airlock-art-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: cacheDir) }
            let artwork = ArtworkLoader(client: client, diskDirectory: cacheDir, sessionConfiguration: mockConfiguration())
            await #expect(throws: LuneAPIError.airlockDeviceRevoked) {
                _ = try await artwork.loadData(for: "/api/v1/items/1/artwork/poster")
            }
            #expect(recorder.requests(path: "/api/v1/items/1/artwork/poster").count == 1, "no refresh-and-retry")
            #expect(recorder.requests(path: "/api/v1/auth/refresh").isEmpty)
            #expect(await client.airlockCredential() == nil)

            // SSE responses are read as a byte stream.
            let session = URLSession(configuration: mockConfiguration())
            let (bytes, response) = try await session.bytes(from: remote.appendingPathComponent("api/v1/events"))
            let status = (response as! HTTPURLResponse).statusCode
            #expect(status == 410)
            #expect(await LuneClient.isAirlockDeviceRevoked(response as! HTTPURLResponse, bytes: bytes))

            // Header missing: the body's error field still counts.
            AirlockMockURLProtocol.handler = { reply($0, 410, revokedBody) }
            let (bodyOnly, bodyOnlyResponse) = try await session.bytes(from: remote.appendingPathComponent("api/v1/events"))
            #expect(await LuneClient.isAirlockDeviceRevoked(bodyOnlyResponse as! HTTPURLResponse, bytes: bodyOnly))

            // An expired session (401) or Lune's bare stream 410 is not a removal.
            for (code, body) in [(401, #"{"status":401,"detail":"token expired"}"#), (410, "stream access is no longer allowed")] {
                AirlockMockURLProtocol.handler = { reply($0, code, body, contentType: "text/plain") }
                let (other, otherResponse) = try await session.bytes(from: remote.appendingPathComponent("api/v1/events"))
                #expect(!(await LuneClient.isAirlockDeviceRevoked(otherResponse as! HTTPURLResponse, bytes: other)))
            }
        }

        @Test("A revoked token (plain 404 everywhere) clears the credential once; JSON 404s and timeouts don't")
        func revocationDetection() async throws {
            let store = InMemoryTokenStore(credentials: signedInCredentials())
            await store.saveAirlockCredential(pairedCredential())
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            _ = await client.loadStoredCredentials()

            let recorder = Recorder()
            await client.setAirlockAdmissionLostHandler { hadCredential in
                _ = recorder.bump(hadCredential ? "lost-with-credential" : "lost-without")
            }
            defer { AirlockMockURLProtocol.handler = nil }

            // Lune's own 404 (JSON) for a missing item: no probe at all.
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                return reply(request, 404, #"{"status":404,"title":"Not Found","detail":"item not found"}"#)
            }
            _ = try? await client.itemDetail(id: "gone")
            try await Task.sleep(for: .milliseconds(150))
            #expect(recorder.requests(path: "/api/v1/system/info").isEmpty)

            // Plain 404 on the API, but the probe times out: a network problem, not a removal.
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                if request.url?.path == "/api/v1/system/info" { throw URLError(.timedOut) }
                return stealth404(request)
            }
            _ = try? await client.libraries()
            #expect(await waitUntil { recorder.requests(path: "/api/v1/system/info").count == 1 })
            try await Task.sleep(for: .milliseconds(100))
            #expect(await client.airlockCredential() != nil)
            #expect(recorder.get("lost-with-credential") == 0)

            // Revoked: everything is Airlock's plain 404.
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                return stealth404(request)
            }
            async let a = try? client.libraries()
            async let b = try? client.continueWatching()
            _ = await (a, b)
            #expect(await waitUntil { recorder.get("lost-with-credential") == 1 })
            #expect(await client.airlockCredential() == nil)
            #expect(await store.loadAirlockCredential(for: remote) == nil)
            // Signing out of Lune is separate: the session tokens are still there.
            #expect(await store.load()?.accessToken == "access-1")
            try await Task.sleep(for: .milliseconds(100))
            #expect(recorder.get("lost-with-credential") == 1, "probes are coalesced, no retry loop")
        }
    }

    // MARK: - AuthSession flow

    @Suite("Airlock sign-in flow")
    @MainActor
    struct SessionTests {
        private func makeSession(store: InMemoryTokenStore) -> AuthSession {
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            return AuthSession(client: client, tokenStore: store)
        }

        @Test("A server that is off at launch keeps the sign-in, and carries on once it is back")
        func unreachableAtLaunch() async throws {
            let store = InMemoryTokenStore()
            try await store.save(StoredCredentials(
                serverURL: remote, sessionID: "s", accessToken: "a", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600)
            ))
            let session = makeSession(store: store)
            AirlockMockURLProtocol.handler = { reply($0, 502, "<html>Bad Gateway</html>") }
            defer { AirlockMockURLProtocol.handler = nil }

            await session.bootstrap()
            #expect(session.state == .unreachable(remote))
            #expect(await store.load() != nil)

            AirlockMockURLProtocol.handler = { request in
                switch request.url!.path {
                case "/api/v1/system/info": return reply(request, 200, systemInfoJSON)
                case "/api/v1/auth/me": return reply(request, 401, #"{"status":401,"detail":"authentication required"}"#)
                default: return reply(request, 401, #"{"status":401,"detail":"authentication required"}"#)
                }
            }
            await session.retryConnection()
            guard case .signedOut = session.state else {
                Issue.record("a server that turns the sign-in away signs out, got \(session.state)")
                return
            }
            #expect(await store.load() == nil)
        }

        @Test("Moving to another server never sends it the old server's token")
        func differentServerDropsToken() async throws {
            let store = InMemoryTokenStore()
            try await store.save(StoredCredentials(
                serverURL: URL(string: "https://old.example.com")!, sessionID: "s", accessToken: "old-token",
                refreshToken: "r", expiresAt: Date().addingTimeInterval(3600)
            ))
            let session = makeSession(store: store)
            AirlockMockURLProtocol.handler = { reply($0, 503, "") }
            await session.bootstrap()
            session.leaveUnreachableServer()
            #expect(session.state == .disconnected)

            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                return reply(request, 200, systemInfoJSON)
            }
            defer { AirlockMockURLProtocol.handler = nil }
            try await session.connect(to: "https://lune.example.com")
            guard case .signedOut = session.state else {
                Issue.record("expected signedOut, got \(session.state)")
                return
            }
            #expect(recorder.requests(path: "/api/v1/system/info").allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
            #expect(recorder.requests(path: "/api/v1/auth/me").isEmpty)
            #expect(await store.load() == nil)
        }

        enum WayIn: CaseIterable {
            /// No Airlock: the sign-in screen, by password or by a code.
            case password, deviceCode
            /// Behind Airlock: one code that also signs in, one that doesn't, one that waits for approval.
            case pairAndSignIn, pairOnly, pendingApproval
            /// An Airlock that already knows this device and answers "waiting for approval" at once.
            case alreadyPending
            case forget
        }

        @Test("No token from the old server is ever sent to the new one, however you pair or sign in", arguments: WayIn.allCases, [3600.0, -60])
        func neverSendsOldTokens(way: WayIn, expiresIn: Double) async throws {
            let store = InMemoryTokenStore()
            try await store.save(StoredCredentials(
                serverURL: URL(string: "https://old.example.com")!, sessionID: "s", accessToken: "old-access",
                refreshToken: "old-refresh", expiresAt: Date().addingTimeInterval(expiresIn)
            ))
            let isPending = way == .pendingApproval || way == .alreadyPending
            if way == .alreadyPending { try await store.saveAirlockCredential(pairedCredential(pending: true, code: "K7M2P9Q3")) }
            let session = makeSession(store: store)
            AirlockMockURLProtocol.handler = { reply($0, 503, "") }
            await session.bootstrap()
            session.leaveUnreachableServer()

            let hasAirlock = way != .password && way != .deviceCode
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                let path = request.url!.path
                if path == "/_airlock/pair" {
                    return reply(request, 201, #"{"device_id":"dev-1","device_token":"airlock-token-abc123","label":"TV","pending":\#(isPending)}"#)
                }
                if hasAirlock {
                    guard request.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken else { return stealth404(request) }
                    if isPending, recorder.get("approved") == 0 { return pending403(request) }
                }
                switch path {
                case "/api/v1/system/info": return reply(request, 200, systemInfoJSON)
                case "/api/v1/auth/pair/redeem" where way == .pairAndSignIn: return reply(request, 200, tokenJSON)
                case "/api/v1/auth/pair/redeem": return redeemRefusal(request, 401, "pair_ticket_invalid", "no")
                case "/api/v1/auth/login" where way == .password: return reply(request, 200, tokenJSON)
                default: return reply(request, 401, #"{"status":401,"detail":"authentication required"}"#)
                }
            }
            defer { AirlockMockURLProtocol.handler = nil }

            try await session.connect(to: "https://lune.example.com")
            #expect(await store.load() == nil, "the old sign-in is dropped once the new server answers")
            switch way {
            case .password:
                try await session.login(username: "gran", password: "pw")
            case .deviceCode:
                _ = try? await session.startDevicePairing()
            case .pairAndSignIn, .pairOnly:
                try await session.pairWithAirlock(code: "k7m2 p9q3", deviceName: "TV")
            case .pendingApproval, .alreadyPending:
                if way == .pendingApproval { try await session.pairWithAirlock(code: "k7m2 p9q3", deviceName: "TV") }
                recorder.set("approved", 1)
                await session.waitForAirlockApproval(initialDelay: 0.01, maxDelay: 0.01)
            case .forget:
                await session.forgetServer(retryDelay: 0)
            }

            let sent = recorder.requests.filter { $0.url?.host == "lune.example.com" }
            #expect(!sent.isEmpty)
            for request in sent {
                let everything = "\(request.url!) \(request.allHTTPHeaderFields ?? [:]) \(String(decoding: bodyData(request), as: UTF8.self))"
                #expect(!everything.contains("old-access") && !everything.contains("old-refresh"), "\(request.url!.path)")
            }
            switch way {
            case .password, .pairAndSignIn: #expect(session.currentUser?.username == "gran")
            default: #expect(session.currentUser == nil)
            }
        }

        @Test("The client itself keeps a sign-in from any server but its own")
        func clientKeepsTokensHome() async throws {
            let store = InMemoryTokenStore()
            let client = LuneClient(baseURL: remote, tokenStore: store, sessionConfiguration: mockConfiguration())
            await client.setCredentials(signedInCredentials())
            await client.setBaseURL(URL(string: "https://new.example.com")!)
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { recorder.record($0); return reply($0, 200, meJSON) }
            defer { AirlockMockURLProtocol.handler = nil }
            for refresh in [false, true] {
                await #expect(throws: LuneAPIError.self) { try await client.validAccessToken(forceRefresh: refresh) }
            }
            await #expect(throws: LuneAPIError.self) { try await client.me() }
            #expect(recorder.requests.isEmpty)
            // The old server may only have been off: going back carries on.
            await client.setBaseURL(remote)
            _ = try await client.me()
            #expect(recorder.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
        }

        @Test("The same address again keeps the sign-in through a fault, and drops it only when refused", arguments: [500, 503, 429, 401, 403])
        func sameServerAgain(status: Int) async throws {
            let store = InMemoryTokenStore()
            try await store.save(signedInCredentials())
            let session = makeSession(store: store)
            AirlockMockURLProtocol.handler = { reply($0, 503, "") }
            await session.bootstrap()
            session.leaveUnreachableServer()

            AirlockMockURLProtocol.handler = { request in
                request.url!.path == "/api/v1/system/info"
                    ? reply(request, 200, systemInfoJSON)
                    : reply(request, status, #"{"status":\#(status),"detail":"no"}"#)
            }
            defer { AirlockMockURLProtocol.handler = nil }
            try await session.connect(to: "https://lune.example.com")
            if status == 401 || status == 403 {
                guard case .signedOut = session.state else { Issue.record("\(session.state)"); return }
                #expect(await store.load() == nil)
            } else {
                #expect(session.state == .unreachable(remote))
                #expect(await store.load() != nil)
            }
        }

        @Test("A remote address that 404s asks for a pairing code instead of failing")
        func connectNeedsPairing() async throws {
            let session = makeSession(store: InMemoryTokenStore())
            AirlockMockURLProtocol.handler = { stealth404($0) }
            defer { AirlockMockURLProtocol.handler = nil }

            let info = try await session.connect(to: "lune.example.com")
            #expect(info == nil)
            #expect(session.state == .airlockPairing(AirlockPairingPrompt(serverURL: remote, reason: .required)))
            #expect(session.serverURL == remote)
        }

        @Test("Another site's HTML 404 is an ordinary connection error, not a pairing prompt")
        func connectWrongSite() async throws {
            let session = makeSession(store: InMemoryTokenStore())
            AirlockMockURLProtocol.handler = { reply($0, 404, "<html><body><h1>Not Found</h1></body></html>", contentType: "text/html") }
            defer { AirlockMockURLProtocol.handler = nil }

            await #expect(throws: LuneAPIError.self) {
                try await session.connect(to: "https://example.org")
            }
            #expect(session.state != .airlockPairing(AirlockPairingPrompt(serverURL: URL(string: "https://example.org")!, reason: .required)))
        }

        @Test("One code: pair, then sign in with the same code, straight to signed in")
        func oneCodeSignIn() async throws {
            let store = InMemoryTokenStore()
            let session = makeSession(store: store)
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                let admitted = request.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken
                switch request.url!.path {
                case "/_airlock/pair":
                    return reply(request, 201, #"{"device_id":"dev-1","device_token":"airlock-token-abc123","label":"Living Room Apple TV","pending":false}"#)
                case "/api/v1/system/info" where admitted:
                    return reply(request, 200, systemInfoJSON)
                case "/api/v1/auth/pair/redeem" where admitted:
                    return reply(request, 200, tokenJSON)
                default:
                    return stealth404(request)
                }
            }
            defer { AirlockMockURLProtocol.handler = nil }

            try await session.connect(to: "https://lune.example.com")
            try await session.pairWithAirlock(code: "k7m2 p9q3", deviceName: "Living Room Apple TV")

            guard case let .signedIn(user) = session.state else {
                Issue.record("expected signedIn, got \(session.state)")
                return
            }
            #expect(user.username == "gran")
            #expect(session.airlockDevice?.deviceID == "dev-1")
            #expect(bodyJSON(try #require(recorder.requests(path: "/api/v1/auth/pair/redeem").first))["code"] as? String == "K7M2P9Q3")

            // Signing out keeps the device credential; only "Forget this server" removes it.
            AirlockMockURLProtocol.handler = { reply($0, 200, #"{"ok":true}"#) }
            await session.signOut()
            #expect(await store.loadAirlockCredential(for: remote)?.deviceToken == airlockToken)
            #expect(await store.load() == nil)
        }

        @Test("Pending approval: waits, polls gently, then signs in by itself")
        func pendingApproval() async throws {
            let store = InMemoryTokenStore()
            let session = makeSession(store: store)
            let recorder = Recorder()
            recorder.set("approved", 0)
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                let hasToken = request.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken
                switch request.url!.path {
                case "/_airlock/pair":
                    return reply(request, 201, #"{"device_id":"dev-1","device_token":"airlock-token-abc123","label":"TV","pending":true,"message":"Device paired — waiting for server admin approval."}"#)
                case _ where !hasToken:
                    return stealth404(request)
                case "/api/v1/system/info":
                    // The admin approves after the second poll.
                    if recorder.bump("polls") < 3 {
                        return pending403(request)
                    }
                    return reply(request, 200, systemInfoJSON)
                case "/api/v1/auth/pair/redeem":
                    return reply(request, 200, tokenJSON)
                default:
                    return stealth404(request)
                }
            }
            defer { AirlockMockURLProtocol.handler = nil }

            try await session.connect(to: "https://lune.example.com")
            try await session.pairWithAirlock(code: "ABCD-EFGH", deviceName: "TV")
            #expect(session.state == .airlockPendingApproval(remote))
            #expect(await store.loadAirlockCredential(for: remote)?.pendingSignInCode == "ABCDEFGH", "survives a relaunch")

            await session.waitForAirlockApproval(initialDelay: 0.01, maxDelay: 0.02)
            guard case .signedIn = session.state else {
                Issue.record("expected signedIn, got \(session.state)")
                return
            }
            #expect(recorder.requests(path: "/api/v1/auth/pair/redeem").count == 1)
            #expect(await store.loadAirlockCredential(for: remote)?.pending == false)
        }

        @Test("A turned-down request (410 device_revoked, or 404 if forgotten) returns to the code screen", arguments: [true, false])
        func pendingDenied(revoked: Bool) async throws {
            let store = InMemoryTokenStore()
            await store.saveServerURL(remote)
            await store.saveAirlockCredential(pairedCredential(pending: true, code: "ABCDEFGH"))
            let session = makeSession(store: store)
            let polls = Recorder()
            AirlockMockURLProtocol.handler = { request in
                if request.url?.path == "/api/v1/system/info", polls.bump("n") == 1 {
                    return reply(request, 403, #"{"error":"pending_approval","detail":"waiting"}"#)
                }
                return revoked ? revoked410(request) : stealth404(request)
            }
            defer { AirlockMockURLProtocol.handler = nil }

            await session.bootstrap()
            #expect(session.state == .airlockPendingApproval(remote))
            await session.waitForAirlockApproval(initialDelay: 0.01, maxDelay: 0.02)
            #expect(session.state == .airlockPairing(AirlockPairingPrompt(serverURL: remote, reason: .approvalDenied)))
            #expect(await store.loadAirlockCredential(for: remote) == nil)
        }

        @Test(
            "Redeem refused (400 pair_ticket_invalid, 403 pair_ticket_wrong_device, 403 account_disabled): Airlock token kept, no refresh",
            arguments: [
                (400, "pair_ticket_invalid"),
                (403, "pair_ticket_wrong_device"),
                (403, "account_disabled"),
            ]
        )
        func redeemFallback(status: Int, code: String) async throws {
            // A stale session from before is in the Keychain: a refusal must not try to refresh it.
            let stale = StoredCredentials(serverURL: remote, sessionID: "old", accessToken: "old-access", refreshToken: "old-refresh", expiresAt: Date().addingTimeInterval(3600))
            let store = InMemoryTokenStore(credentials: stale)
            let session = makeSession(store: store)
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                switch request.url!.path {
                case "/_airlock/pair":
                    return reply(request, 201, #"{"device_id":"dev-1","device_token":"airlock-token-abc123","label":"TV","pending":false}"#)
                case "/api/v1/system/info":
                    return reply(request, 200, systemInfoJSON)
                case "/api/v1/auth/pair/redeem":
                    return redeemRefusal(request, status, code, "Some words for people.")
                case "/api/v1/auth/me":
                    // The stale session is no good either.
                    return reply(request, 403, #"{"status":403,"detail":"session revoked"}"#)
                default:
                    return stealth404(request)
                }
            }
            defer { AirlockMockURLProtocol.handler = nil }

            await store.saveServerURL(remote)
            try await session.connect(to: "https://lune.example.com")
            try await session.pairWithAirlock(code: "ABCD-EFGH", deviceName: "TV")
            guard case .signedOut = session.state else {
                Issue.record("expected signedOut, got \(session.state)")
                return
            }
            #expect(await store.loadAirlockCredential(for: remote)?.deviceToken == airlockToken)
            #expect(await store.loadAirlockCredential(for: remote)?.pendingSignInCode == nil)
            #expect(recorder.requests(path: "/api/v1/auth/refresh").isEmpty)
            if code == "account_disabled" {
                // Another sign-in won't help: say why.
                #expect(session.lastError == AirlockSignInRefusal.accountDisabled.message)
            } else {
                #expect(session.lastError == nil, "tvOS starts its own sign-in code straight away")
            }
        }

        @Test("Redeem rate-limited: honours Retry-After once with the same code, then signs in")
        func redeemRateLimited() async throws {
            let store = InMemoryTokenStore()
            let session = makeSession(store: store)
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                switch request.url!.path {
                case "/_airlock/pair":
                    return reply(request, 201, #"{"device_id":"dev-1","device_token":"airlock-token-abc123","label":"Living Room","pending":false}"#)
                case "/api/v1/system/info":
                    return reply(request, 200, systemInfoJSON)
                case "/api/v1/auth/pair/redeem":
                    if recorder.bump("redeem") == 1 {
                        let response = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "1", "Content-Type": "application/json"])!
                        return (response, Data(#"{"status":429,"detail":"too many attempts"}"#.utf8))
                    }
                    return reply(request, 200, tokenJSON)
                default:
                    return stealth404(request)
                }
            }
            defer { AirlockMockURLProtocol.handler = nil }

            try await session.connect(to: "https://lune.example.com")
            let started = Date()
            try await session.pairWithAirlock(code: "ABCD-EFGH", deviceName: "Apple TV")
            guard case .signedIn = session.state else {
                Issue.record("expected signedIn, got \(session.state)")
                return
            }
            #expect(Date().timeIntervalSince(started) >= 0.9)
            let redeems = recorder.requests(path: "/api/v1/auth/pair/redeem")
            #expect(redeems.count == 2)
            #expect(redeems.allSatisfy { bodyJSON($0)["code"] as? String == "ABCDEFGH" })
            // The label typed on the phone wins over device_name; the app keeps what the server says.
            #expect(session.airlockDevice?.label == "Living Room")
        }

        @Test("Launching with a removed device goes to the pairing screen saying so")
        func bootstrapRevoked() async throws {
            let store = InMemoryTokenStore(credentials: signedInCredentials())
            await store.saveAirlockCredential(pairedCredential())
            let session = makeSession(store: store)
            AirlockMockURLProtocol.handler = { revoked410($0) }
            defer { AirlockMockURLProtocol.handler = nil }

            await session.bootstrap()
            #expect(session.state == .airlockPairing(AirlockPairingPrompt(serverURL: remote, reason: .deviceRemoved)))
            #expect(await waitUntil { await store.loadAirlockCredential(for: remote) == nil })
        }

        @Test("Removed mid-session (410 device_revoked, or the 404 fallback): back to the pairing screen saying so", arguments: [true, false])
        func revokedWhileSignedIn(deviceRevoked: Bool) async throws {
            let store = InMemoryTokenStore(credentials: signedInCredentials())
            await store.saveAirlockCredential(pairedCredential())
            let session = makeSession(store: store)
            let recorder = Recorder()
            recorder.set("revoked", 0)
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                if recorder.get("revoked") == 1 {
                    return deviceRevoked ? revoked410(request) : stealth404(request)
                }
                switch request.url!.path {
                case "/api/v1/system/info": return reply(request, 200, systemInfoJSON)
                case "/api/v1/auth/me": return reply(request, 200, meJSON)
                default: return reply(request, 200, #"{"libraries":[]}"#)
                }
            }
            defer { AirlockMockURLProtocol.handler = nil }

            await session.bootstrap()
            guard case .signedIn = session.state else {
                Issue.record("expected signedIn, got \(session.state)")
                return
            }
            #expect(session.airlockDevice?.deviceID == "dev-1")

            recorder.set("revoked", 1)
            _ = try? await session.client.libraries()
            #expect(await waitUntil { await session.state == .airlockPairing(AirlockPairingPrompt(serverURL: remote, reason: .deviceRemoved)) })
            #expect(session.airlockDevice == nil)
            #expect(session.currentUser == nil)
            #expect(recorder.requests(path: "/api/v1/auth/refresh").isEmpty)
        }

        @Test(
            "Forget this server: sign out while admitted, then DELETE /_airlock/device (503 retried), then delete the token",
            arguments: [[204], [404], [503, 204], [503, 503, 503]]
        )
        func forgetServer(deleteStatuses: [Int]) async throws {
            let store = InMemoryTokenStore(credentials: signedInCredentials())
            await store.saveAirlockCredential(pairedCredential())
            let session = makeSession(store: store)
            let recorder = Recorder()
            AirlockMockURLProtocol.handler = { request in
                recorder.record(request)
                switch (request.httpMethod ?? "GET", request.url!.path) {
                case (_, "/api/v1/system/info"): return reply(request, 200, systemInfoJSON)
                case (_, "/api/v1/auth/me"): return reply(request, 200, meJSON)
                case ("POST", "/api/v1/auth/logout"): return reply(request, 200, #"{"ok":true}"#)
                case ("DELETE", "/_airlock/device"):
                    let attempt = min(recorder.bump("delete"), deleteStatuses.count) - 1
                    switch deleteStatuses[attempt] {
                    case 204: return reply(request, 204, "")
                    case 503: return reply(request, 503, "state storage unavailable\n", contentType: "text/plain")
                    default: return stealth404(request)
                    }
                default: return stealth404(request)
                }
            }
            defer { AirlockMockURLProtocol.handler = nil }

            await session.bootstrap()
            await session.forgetServer(retryDelay: 0.01)

            let paths = recorder.requests.map { "\($0.httpMethod ?? "") \($0.url!.path)" }
            let logoutIndex = try #require(paths.firstIndex(of: "POST /api/v1/auth/logout"))
            let forgetIndex = try #require(paths.firstIndex(of: "DELETE /_airlock/device"))
            #expect(logoutIndex < forgetIndex, "sign out first, while the device is still admitted")

            let logout = recorder.requests[logoutIndex]
            #expect(logout.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken)
            #expect(logout.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
            let forget = recorder.requests[forgetIndex]
            #expect(forget.value(forHTTPHeaderField: AirlockHeader.token) == airlockToken)
            #expect(forget.value(forHTTPHeaderField: "Authorization") == nil, "no Lune session needed")
            #expect(recorder.requests(path: "/api/v1/airlock/devices/dev-1").isEmpty)

            #expect(recorder.get("delete") == deleteStatuses.count, "503 is retried, up to three tries")
            #expect(session.state == .disconnected)
            #expect(session.airlockDevice == nil)
            #expect(await store.loadAirlockCredential(for: remote) == nil, "forgotten locally either way")
            #expect(await store.load() == nil)
            if deleteStatuses.last == 503 {
                #expect(session.lastError?.contains("couldn't be reached") == true)
            } else {
                #expect(session.lastError == nil, "404 means already removed")
            }
        }
    }

}

private let revokedBody = #"{"error":"device_revoked","detail":"this device was removed from the server; pair it again"}"#
