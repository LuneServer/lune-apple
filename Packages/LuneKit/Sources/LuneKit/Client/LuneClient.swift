import Foundation

/// Prevents leaking `Authorization` and Airlock token headers across host/port redirects.
final class OriginScopedRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let originalURL = task.originalRequest?.url,
              let newURL = request.url else {
            completionHandler(request)
            return
        }
        if LuneClient.isSameOrigin(newURL, as: originalURL) {
            completionHandler(request)
        } else {
            var sanitized = request
            sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
            sanitized.setValue(nil, forHTTPHeaderField: AirlockHeader.token)
            completionHandler(sanitized)
        }
    }
}

public actor LuneClient {
    public private(set) var baseURL: URL
    private let session: URLSession
    private let tokenStore: TokenStore
    private nonisolated let decoder: JSONDecoder
    private let encoder: JSONEncoder

    private var credentials: StoredCredentials?
    private var refreshTask: Task<TokenResponse, Error>?
    private var onSessionInvalidated: (@Sendable () -> Void)?

    /// Airlock device credential for `baseURL`'s origin (nil on LAN or servers without Airlock).
    private var airlock: AirlockCredential?
    private var onAirlockAdmissionLost: (@Sendable (_ hadCredential: Bool) -> Void)?
    private var admissionProbeTask: Task<Void, Never>?
    private var lastAdmittedProbeAt: Date?

    public init(
        baseURL: URL,
        tokenStore: TokenStore = KeychainTokenStore(),
        sessionConfiguration: URLSessionConfiguration = .default
    ) {
        self.baseURL = Self.normalizeBaseURL(baseURL)
        self.tokenStore = tokenStore
        self.decoder = LuneDateCoding.makeDecoder()
        self.encoder = LuneDateCoding.makeEncoder()
        let config = sessionConfiguration
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        self.session = URLSession(
            configuration: config,
            delegate: OriginScopedRedirectDelegate(),
            delegateQueue: nil
        )
    }

    public static func normalizeBaseURL(_ url: URL) -> URL {
        var raw = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        return URL(string: raw) ?? url
    }

    public static func parseServerURL(_ rawInput: String) throws -> URL {
        var trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LuneAPIError.invalidServerURL(rawInput)
        }
        if !trimmed.contains("://") {
            trimmed = "\(defaultScheme(forSchemelessAddress: trimmed))://\(trimmed)"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty else {
            throw LuneAPIError.invalidServerURL(rawInput)
        }
        return url
    }

    /// Scheme for an address typed without one. A Lune server on the LAN speaks plain HTTP on
    /// `:5863` (`LUNE_EDGE_MODE=local`), so LAN-looking addresses (IP literals, `localhost`,
    /// `*.local`, or the default port) get `http`; domains and Tailscale names get `https`.
    static func defaultScheme(forSchemelessAddress address: String) -> String {
        guard let components = URLComponents(string: "placeholder://\(address)"),
              let rawHost = components.host?.lowercased(), !rawHost.isEmpty else {
            return "https"
        }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if components.port == 5863 { return "http" }
        if host == "localhost" || host.hasSuffix(".local") { return "http" }
        let isIPv4 = host.split(separator: ".").count == 4
            && host.split(separator: ".").allSatisfy { UInt8($0) != nil }
        let isIPv6 = host.contains(":") && host.allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." }
        return isIPv4 || isIPv6 ? "http" : "https"
    }

    public func setBaseURL(_ url: URL) async {
        self.baseURL = Self.normalizeBaseURL(url)
        await reloadAirlockCredential()
    }

    public func setSessionInvalidatedHandler(_ handler: (@Sendable () -> Void)?) {
        self.onSessionInvalidated = handler
    }

    public func setCredentials(_ creds: StoredCredentials?) async {
        self.credentials = creds
        if let creds {
            let previousOrigin = AirlockCredential.origin(of: baseURL)
            self.baseURL = Self.normalizeBaseURL(creds.serverURL)
            try? await tokenStore.save(creds)
            if AirlockCredential.origin(of: baseURL) != previousOrigin {
                await reloadAirlockCredential()
            }
        } else {
            try? await tokenStore.clear()
        }
    }

    public func currentCredentials() -> StoredCredentials? {
        credentials
    }

    public func loadStoredCredentials() async -> StoredCredentials? {
        if let stored = await tokenStore.load() {
            self.credentials = stored
            self.baseURL = Self.normalizeBaseURL(stored.serverURL)
            await reloadAirlockCredential()
            return stored
        }
        if let storedURL = await tokenStore.loadServerURL() {
            self.baseURL = Self.normalizeBaseURL(storedURL)
            await reloadAirlockCredential()
        }
        return nil
    }

    /// Resolves a server-relative path (e.g. `/api/v1/items/123/artwork/poster` or `/stream/...`)
    /// or passes through an absolute URL (e.g. `https://image.tmdb.org/...`).
    public func resolveURL(_ pathOrURL: String) -> URL? {
        let trimmed = pathOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let normalizedPath = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
        return URL(string: baseURL.absoluteString + normalizedPath)
    }

    public func isSameOrigin(_ url: URL) -> Bool {
        Self.isSameOrigin(url, as: baseURL)
    }

    /// Whether `url` has the same scheme, host and port as `base`. The scheme matters: a
    /// server reached over `https` must never have its bearer token sent to `http://` on the same
    /// host and port, where anyone on the path could read it.
    static func isSameOrigin(_ url: URL, as base: URL) -> Bool {
        guard let urlScheme = url.scheme?.lowercased(),
              let baseScheme = base.scheme?.lowercased(),
              urlScheme == baseScheme,
              let urlHost = url.host?.lowercased(),
              let baseHost = base.host?.lowercased() else {
            return false
        }
        let urlPort = url.port ?? (urlScheme == "https" ? 443 : 80)
        let basePort = base.port ?? (baseScheme == "https" ? 443 : 80)
        return urlHost == baseHost && urlPort == basePort
    }

    /// True when `url` is plain `http` to an address that looks like it is on the internet. The
    /// apps allow cleartext HTTP because a Lune server on a home network speaks it on `:5863`
    /// (App Transport Security cannot exempt `.lan` or `.home.arpa` names), so they warn instead:
    /// a password or token sent this way can be read by anyone between you and the server.
    /// Private, loopback, link-local and Tailscale (CGNAT `100.64.0.0/10`, `*.ts.net`) addresses,
    /// `localhost`, single-label names and local suffixes (`.local`, `.lan`, `.home`,
    /// `.home.arpa`, `.internal`, `.localdomain`) count as local.
    public static func isCleartextToPublicHost(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", let rawHost = url.host?.lowercased(), !rawHost.isEmpty else {
            return false
        }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if let octets = ipv4Octets(host) {
            return isPublicIPv4(octets)
        }
        if host.contains(":") {
            if host == "::1" { return false }
            if host.hasPrefix("fe8") || host.hasPrefix("fe9") || host.hasPrefix("fea") || host.hasPrefix("feb") { return false }
            if host.hasPrefix("fc") || host.hasPrefix("fd") { return false }
            if host.hasPrefix("::ffff:"), let mapped = ipv4Octets(String(host.dropFirst(7))) {
                return isPublicIPv4(mapped)
            }
            return true
        }
        if host == "localhost" || !host.contains(".") { return false }
        let localSuffixes = [".local", ".lan", ".home", ".home.arpa", ".internal", ".localdomain", ".localhost", ".ts.net"]
        return !localSuffixes.contains { host.hasSuffix($0) }
    }

    private static func isPublicIPv4(_ octets: [UInt8]) -> Bool {
        switch (octets[0], octets[1]) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): return false
        case (172, 16...31): return false
        case (100, 64...127): return false // Tailscale / CGNAT
        default: return true
        }
    }

    private static func ipv4Octets(_ host: String) -> [UInt8]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { UInt8($0) }
        return octets.count == 4 ? octets : nil
    }

    /// The sign-in, if it belongs to the server requests go to now. After a change of address the
    /// old one may still be here (that server may only be off), and must never reach the new one.
    private var credentialsForCurrentServer: StoredCredentials? {
        guard let credentials, isSameOrigin(credentials.serverURL) else { return nil }
        return credentials
    }

    /// Returns a valid Bearer access token, proactively refreshing if within 120 seconds of expiry.
    /// Every token the client sends comes from here or from `performCoalescedRefresh`.
    public func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        guard let creds = credentialsForCurrentServer else {
            throw LuneAPIError.unauthenticated
        }
        if forceRefresh || creds.expiresAt.timeIntervalSinceNow < 120 {
            let refreshed = try await performCoalescedRefresh(expectedRefreshToken: creds.refreshToken)
            return refreshed.accessToken
        }
        return creds.accessToken
    }

    // MARK: - Airlock (lune-airlock)

    /// The Airlock device credential for the current server, if this device is paired with it.
    public func airlockCredential() -> AirlockCredential? {
        airlock
    }

    /// Called (off the main actor) when requests that used to work start getting Airlock's plain
    /// 404 and a probe of `/api/v1/system/info` confirms it: the device was revoked or expired
    /// (`hadCredential == true`, the credential has already been deleted), or the server turned
    /// Airlock on (`false`).
    public func setAirlockAdmissionLostHandler(_ handler: (@Sendable (_ hadCredential: Bool) -> Void)?) {
        self.onAirlockAdmissionLost = handler
    }

    /// The Airlock token to send with a request to `url`: only to the origin it was issued for
    /// (so it never reaches TMDB or any other host), and never on `/_airlock/pair` or stream
    /// passes (`/_airlock/s/...`). Still sent on `/_airlock/device`. `nil` on LAN or servers
    /// without Airlock.
    public func airlockToken(for url: URL) -> String? {
        guard let airlock, Self.isSameOrigin(url, as: airlock.serverURL) else { return nil }
        let path = url.path
        if path == "/_airlock/pair" || path.hasPrefix("/_airlock/pair/") || path.hasPrefix("/_airlock/s/") {
            return nil
        }
        return airlock.deviceToken
    }

    /// `request` with `X-Lune-Airlock-Token` set when its URL is the paired Airlock origin
    /// (excluding `/_airlock/pair` and `/_airlock/s/...` stream passes).
    public func withAirlockHeader(_ request: URLRequest) -> URLRequest {
        guard let url = request.url, let token = airlockToken(for: url) else { return request }
        var request = request
        request.setValue(token, forHTTPHeaderField: AirlockHeader.token)
        return request
    }

    /// Admits this device to the current server with a pairing code (`POST {base}/_airlock/pair`)
    /// and stores the device token in the Keychain for this origin. The code is single-use:
    /// Airlock consumes it on the first valid attempt, so it is kept in the credential for the
    /// one-code sign-in (`redeemAirlockSignIn`) that follows.
    @discardableResult
    public func pairAirlockDevice(code rawCode: String, deviceName: String) async throws -> AirlockPairResponse {
        let code = AirlockPairingCode.normalize(rawCode)
        guard !code.isEmpty else { throw AirlockPairError.codeRejected }
        let body = try encoder.encode(AirlockPairRequest(code: code, deviceName: deviceName))
        // A stale token for this origin is dropped first (and never sent on /_airlock/pair).
        await forgetAirlockCredential()
        let request = try buildRequest(method: "POST", path: "/_airlock/pair", queryItems: [], bodyData: body, bearerToken: nil)
        let (data, response) = try await executeDataRequest(request)
        switch response.statusCode {
        case 200..<300:
            break
        case 404:
            throw AirlockPairError.codeRejected
        case 403:
            let envelope = try? JSONDecoder().decode(ProblemDetailsEnvelope.self, from: data)
            if envelope?.error?.localizedCaseInsensitiveContains("maximum") == true {
                throw AirlockPairError.deviceLimitReached
            }
            throw LuneAPIError.from(response: response, data: data)
        case 503:
            throw AirlockPairError.serverUnavailable
        default:
            throw LuneAPIError.from(response: response, data: data)
        }
        let paired = try await Self.decodeOffActor(AirlockPairResponse.self, from: data, using: decoder)
        let credential = AirlockCredential(
            serverURL: baseURL,
            deviceID: paired.deviceID,
            deviceToken: paired.deviceToken,
            label: paired.label,
            pending: paired.pending,
            pendingSignInCode: code
        )
        airlock = credential
        lastAdmittedProbeAt = nil
        try? await tokenStore.saveAirlockCredential(credential)
        return paired
    }

    /// One-code sign-in: exchanges the pairing code this device just paired with for a Lune
    /// session (`POST /api/v1/auth/pair/redeem`), stored exactly like a password login. Refusals
    /// throw `.airlockSignInRefused`, keyed on `X-Lune-Pair-Error` (`pair_ticket_invalid`,
    /// `pair_ticket_wrong_device`, `account_disabled`); they are never 401s and the call is
    /// unauthenticated, so they can't trigger a token refresh. The code is forgotten after a
    /// refusal; after a network failure or `429` it is kept for a retry.
    @discardableResult
    public func redeemAirlockSignIn(code rawCode: String, clientName: String?) async throws -> TokenResponse {
        let token: TokenResponse
        do {
            token = try await send(
                method: "POST",
                path: "/api/v1/auth/pair/redeem",
                body: AirlockRedeemRequest(code: AirlockPairingCode.normalize(rawCode), clientKind: "app", clientName: clientName),
                authenticated: false
            )
        } catch let error as LuneAPIError {
            switch error {
            case .networkError, .rateLimited:
                break // worth retrying with the same code
            default:
                await clearAirlockSignInCode()
            }
            throw error
        }
        await clearAirlockSignInCode()
        await applyTokenResponse(token)
        return token
    }

    /// Drops the remembered pairing code once the one-code sign-in has been tried.
    public func clearAirlockSignInCode() async {
        guard var credential = airlock, credential.pendingSignInCode != nil else { return }
        credential.pendingSignInCode = nil
        airlock = credential
        try? await tokenStore.saveAirlockCredential(credential)
    }

    /// Probes `GET /api/v1/system/info` (with the Airlock token, if any) to see whether this
    /// device gets through the server's Airlock. Throws only for transport failures (no response,
    /// timeout), never for Airlock's 404, so "offline" and "not admitted" stay distinct.
    public func checkAirlockAdmission() async throws -> AirlockAdmission {
        let request = try buildRequest(method: "GET", path: "/api/v1/system/info", queryItems: [], bodyData: nil, bearerToken: nil)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await executeDataRequest(request, probingAdmission: true)
        } catch LuneAPIError.airlockDeviceRevoked {
            return .deviceRevoked
        }
        switch response.statusCode {
        case 200..<300:
            lastAdmittedProbeAt = Date()
            if var credential = airlock, credential.pending {
                credential.pending = false
                airlock = credential
                try? await tokenStore.saveAirlockCredential(credential)
            }
            return .admitted
        case 403 where LuneAPIError.from(response: response, data: data) == .airlockPendingApproval:
            return .pendingApproval
        case 404:
            return .notAdmitted
        default:
            throw LuneAPIError.from(response: response, data: data)
        }
    }

    /// Deletes this server's Airlock credential from memory and the Keychain ("Forget this
    /// server", or a revoked device). Session tokens are untouched.
    public func forgetAirlockCredential() async {
        let origin = AirlockCredential.origin(of: baseURL)
        airlock = nil
        lastAdmittedProbeAt = nil
        try? await tokenStore.clearAirlockCredential(for: origin)
    }

    /// Opens a short-lived pairing code a new TV or phone can use to join
    /// (`POST /api/v1/airlock/pair`).
    public func openAirlockPairingWindow(label: String? = nil) async throws -> AirlockPairWindow {
        try await send(
            method: "POST",
            path: "/api/v1/airlock/pair",
            body: AirlockOpenPairRequest(label: label),
            authenticated: true
        )
    }

    /// `GET /api/v1/airlock/status`: whether the server runs Airlock (any signed-in user).
    public func airlockStatus() async throws -> AirlockStatus {
        try await send(method: "GET", path: "/api/v1/airlock/status", authenticated: true)
    }

    /// Removes this device from the server's Airlock with only its Airlock token
    /// (`DELETE /_airlock/device`), freeing its slot in the account's device limit; no Lune session
    /// is needed, so call it after signing out. `204` and `404` (already gone) both count as done.
    /// Does not delete the local credential: follow with `forgetAirlockCredential()`.
    public func removeAirlockDeviceFromServer() async throws {
        guard airlock != nil else { return }
        let request = try buildRequest(method: "DELETE", path: "/_airlock/device", queryItems: [], bodyData: nil, bearerToken: nil)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await executeDataRequest(request)
        } catch LuneAPIError.airlockDeviceRevoked {
            return
        }
        guard (200..<300).contains(response.statusCode) || response.statusCode == 404 else {
            throw LuneAPIError.from(response: response, data: data)
        }
    }

    /// Airlock said `410 device_revoked` for a request sent with `token`. Deletes the credential
    /// (unless it has since been replaced by a new pairing) and reports the device as removed.
    /// Safe to call from several failing requests at once: only the first one acts.
    func noteAirlockDeviceRevoked(token: String?) {
        guard let airlock, token == nil || airlock.deviceToken == token else { return }
        self.airlock = nil
        lastAdmittedProbeAt = nil
        let origin = airlock.serverURL
        let store = tokenStore
        let handler = onAirlockAdmissionLost
        Task {
            try? await store.clearAirlockCredential(for: origin)
            handler?(true)
        }
    }

    /// Called when a request got a plain-text 404 (what Airlock answers to a device it no longer
    /// admits, and what chi answers for a route an older server lacks). Probes `system/info` once
    /// (coalesced, and skipped for 30 s after a successful probe); only a clean 404 there counts.
    /// Network failures never count, so a flaky connection can't unpair a TV.
    func noteSuspectedAirlockRejection() {
        guard admissionProbeTask == nil else { return }
        if let last = lastAdmittedProbeAt, Date().timeIntervalSince(last) < 30 { return }
        admissionProbeTask = Task {
            defer { self.admissionProbeTask = nil }
            guard let admission = try? await self.checkAirlockAdmission(), admission == .notAdmitted else { return }
            let hadCredential = self.airlock != nil
            if hadCredential {
                await self.forgetAirlockCredential()
            }
            self.onAirlockAdmissionLost?(hadCredential)
        }
    }

    private func reloadAirlockCredential() async {
        let origin = AirlockCredential.origin(of: baseURL)
        guard airlock?.serverURL != origin else { return }
        let loaded = await tokenStore.loadAirlockCredential(for: origin)
        // `baseURL` may have moved on while the Keychain read was suspended.
        if AirlockCredential.origin(of: baseURL) == origin {
            airlock = loaded
            lastAdmittedProbeAt = nil
        }
    }

    // MARK: - 1. System & Health

    public func health() async throws -> HealthStatus {
        try await send(method: "GET", path: "/healthz", authenticated: false)
    }

    private static let systemInfoPath = "/api/v1/system/info"

    public func systemInfo() async throws -> SystemInfo {
        let info: SystemInfo = try await send(method: "GET", path: Self.systemInfoPath, authenticated: false)
        guard info.brand == "Lune" else {
            throw LuneAPIError.notLuneServer(info.brand)
        }
        return info
    }

    // MARK: - 2. Authentication & Sessions

    public func startDevicePairing(clientName: String? = nil) async throws -> DeviceStartResponse {
        try await send(
            method: "POST",
            path: "/api/v1/auth/device",
            body: DeviceStartRequest(clientName: clientName),
            authenticated: false
        )
    }

    public func pollDeviceToken(deviceCode: String) async throws -> TokenResponse {
        let token: TokenResponse = try await send(
            method: "POST",
            path: "/api/v1/auth/device/token",
            body: DeviceTokenRequest(deviceCode: deviceCode),
            authenticated: false,
            isDeviceTokenPoll: true
        )
        await applyTokenResponse(token)
        return token
    }

    /// Approves another device's pairing code for the signed-in user (`POST /api/v1/auth/device/approve`).
    /// Unknown or expired codes fail with `LuneAPIError.notFound`.
    @discardableResult
    public func approveDevice(userCode: String) async throws -> DeviceApproveResponse {
        try await send(
            method: "POST",
            path: "/api/v1/auth/device/approve",
            body: DeviceApproveRequest(userCode: userCode),
            authenticated: true
        )
    }

    /// Describes the device behind a pairing code without approving it (servers with
    /// `SystemInfo.deviceApprovalLookup`).
    public func lookupDevice(userCode: String) async throws -> PendingDevice {
        try await send(
            method: "POST",
            path: "/api/v1/auth/device/lookup",
            body: DeviceApproveRequest(userCode: userCode),
            authenticated: true
        )
    }

    /// Rejects a pairing code: the device's sign-in fails instead of waiting for it to expire.
    public func denyDevice(userCode: String) async throws -> DeviceDenyResponse {
        try await send(
            method: "POST",
            path: "/api/v1/auth/device/deny",
            body: DeviceApproveRequest(userCode: userCode),
            authenticated: true
        )
    }

    public func login(
        username: String,
        password: String,
        totpCode: String? = nil,
        clientName: String? = nil
    ) async throws -> TokenResponse {
        let token: TokenResponse = try await send(
            method: "POST",
            path: "/api/v1/auth/login",
            body: LoginRequest(
                username: username,
                password: password,
                totpCode: totpCode,
                clientKind: "app",
                clientName: clientName
            ),
            authenticated: false
        )
        await applyTokenResponse(token)
        return token
    }

    @discardableResult
    public func logout() async throws -> LogoutResponse {
        let response: LogoutResponse = try await send(method: "POST", path: "/api/v1/auth/logout", authenticated: true)
        await setCredentials(nil)
        return response
    }

    public func me() async throws -> MeResponse {
        try await send(method: "GET", path: "/api/v1/auth/me", authenticated: true)
    }

    public func sessions() async throws -> [SessionDTO] {
        let response: SessionsResponse = try await send(method: "GET", path: "/api/v1/auth/sessions", authenticated: true)
        return response.sessions
    }

    public func revokeSession(id: String) async throws {
        try await sendNoContent(method: "DELETE", path: "/api/v1/auth/sessions/\(encodePathSegment(id))", authenticated: true)
    }

    public func revokeOtherSessions() async throws -> Int64 {
        let response: RevokeSessionsResponse = try await send(
            method: "POST",
            path: "/api/v1/auth/sessions/revoke-others",
            authenticated: true
        )
        return response.revokedCount
    }

    // MARK: - 3. Libraries & Items

    public func libraries() async throws -> [LibraryDTO] {
        let response: LibrariesListResponse = try await send(method: "GET", path: "/api/v1/libraries", authenticated: true)
        return response.libraries
    }

    public func libraryFacets(libraryID: String) async throws -> LibraryFacets {
        try await send(
            method: "GET",
            path: "/api/v1/libraries/\(encodePathSegment(libraryID))/facets",
            authenticated: true
        )
    }

    public func items(query: MediaListQuery = MediaListQuery()) async throws -> ListItemsResponse {
        try await send(
            method: "GET",
            path: "/api/v1/items",
            queryItems: query.queryItems(),
            authenticated: true
        )
    }

    public func itemDetail(id: String) async throws -> MediaItemDetailDTO {
        try await send(
            method: "GET",
            path: "/api/v1/items/\(encodePathSegment(id))",
            authenticated: true
        )
    }

    public func itemChapters(id: String) async throws -> [ChapterInfo] {
        try await itemDetail(id: id).chapters
    }

    public func similarItems(id: String, limit: Int = 12) async throws -> SimilarItemsResponse {
        try await send(
            method: "GET",
            path: "/api/v1/items/\(encodePathSegment(id))/similar",
            queryItems: [.init(name: "limit", value: String(min(24, max(1, limit))))],
            authenticated: true
        )
    }

    public func directLink(itemID: String) async throws -> DirectLinkDTO {
        try await send(
            method: "POST",
            path: "/api/v1/items/\(encodePathSegment(itemID))/direct-link",
            authenticated: true
        )
    }

    // MARK: - 4. Series

    /// A library's Recently Added cards (`GET /api/v1/libraries/{id}/recent`), newest first: a lone new
    /// episode as that episode, two or more episodes of a series added within 24 h as the series.
    public func recentlyAdded(libraryID: String, limit: Int = 20) async throws -> [RecentlyAddedEntryDTO] {
        let response: RecentlyAddedResponse = try await send(
            method: "GET",
            path: "/api/v1/libraries/\(encodePathSegment(libraryID))/recent",
            queryItems: [.init(name: "limit", value: String(min(50, max(1, limit))))],
            authenticated: true
        )
        return response.items
    }

    public func series(query: SeriesListQuery = SeriesListQuery()) async throws -> [SeriesSummaryDTO] {
        try await seriesList(query: query).series
    }

    /// `series(query:)` with the list's first letters, when asked for and the server has them.
    public func seriesList(query: SeriesListQuery) async throws -> ListSeriesResponse {
        try await send(
            method: "GET",
            path: "/api/v1/series",
            queryItems: query.queryItems(),
            authenticated: true
        )
    }

    public func seriesDetail(libraryID: String? = nil, title: String) async throws -> SeriesDetailDTO {
        var queryItems: [URLQueryItem] = [.init(name: "title", value: title)]
        if let libraryID, !libraryID.isEmpty {
            queryItems.append(.init(name: "library_id", value: libraryID))
        }
        return try await send(
            method: "GET",
            path: "/api/v1/series/detail",
            queryItems: queryItems,
            authenticated: true
        )
    }

    @discardableResult
    public func markSeriesWatched(
        libraryID: String,
        title: String,
        seasonNumber: Int? = nil,
        completed: Bool
    ) async throws -> SeriesBulkResponse {
        try await send(
            method: "POST",
            path: "/api/v1/series/watched",
            body: SeriesWatchedRequest(
                libraryID: libraryID,
                title: title,
                seasonNumber: seasonNumber,
                completed: completed
            ),
            authenticated: true
        )
    }

    // MARK: - 5. Continue Watching, Next Up, Watchlist & Favorites

    public func continueWatching(limit: Int = 20) async throws -> [ContinueWatchingItemDTO] {
        let response: ContinueWatchingResponse = try await send(
            method: "GET",
            path: "/api/v1/playback/continue",
            queryItems: [.init(name: "limit", value: String(min(50, max(1, limit))))],
            authenticated: true
        )
        return response.items
    }

    public func nextUp(limit: Int = 20) async throws -> [NextUpItemDTO] {
        let response: NextUpResponse = try await send(
            method: "GET",
            path: "/api/v1/playback/next-up",
            queryItems: [.init(name: "limit", value: String(min(50, max(1, limit))))],
            authenticated: true
        )
        return response.items
    }

    /// Merges Continue Watching and Next Up into a single deduplicated shelf (by item ID and by `(library_id, series_title)`),
    /// sorted by recent activity: Continue Watching by `last_played_at`, Next Up by `activity_at` (falling back to
    /// `last_played_at`), so a newly added episode of a caught-up show comes first. Matches `lune-web`'s `combine_next_up` behavior.
    public static func combineContinueWatching(
        _ continueItems: [ContinueWatchingItemDTO],
        nextUp nextUpItems: [NextUpItemDTO]
    ) -> [HomeUpNextItem] {
        var seenItemIDs = Set<String>()
        var seenSeriesKeys = Set<String>()
        var merged: [HomeUpNextItem] = []

        for entry in continueItems {
            guard seenItemIDs.insert(entry.item.id).inserted else { continue }
            if let seriesTitle = entry.item.seriesTitle, !seriesTitle.isEmpty {
                let seriesKey = "\(entry.item.libraryID)::\(seriesTitle.lowercased())"
                seenSeriesKeys.insert(seriesKey)
            }
            merged.append(
                HomeUpNextItem(
                    item: entry.item,
                    progress: entry.progress,
                    lastPlayedAt: entry.progress.lastPlayedAt ?? entry.item.createdAt,
                    isNextUp: false
                )
            )
        }

        for entry in nextUpItems {
            guard seenItemIDs.insert(entry.item.id).inserted else { continue }
            if let seriesTitle = entry.item.seriesTitle, !seriesTitle.isEmpty {
                let seriesKey = "\(entry.item.libraryID)::\(seriesTitle.lowercased())"
                guard seenSeriesKeys.insert(seriesKey).inserted else { continue }
            }
            merged.append(
                HomeUpNextItem(
                    item: entry.item,
                    progress: nil,
                    lastPlayedAt: entry.lastPlayedAt,
                    activityAt: entry.sortDate,
                    isNextUp: true
                )
            )
        }

        merged.sort { $0.activityAt > $1.activityAt }
        return merged
    }

    public func watchlist(limit: Int = 50, offset: Int = 0) async throws -> ListItemsResponse {
        try await send(
            method: "GET",
            path: "/api/v1/users/me/watchlist",
            queryItems: [
                .init(name: "limit", value: String(min(200, max(1, limit)))),
                .init(name: "offset", value: String(max(0, offset)))
            ],
            authenticated: true
        )
    }

    @discardableResult
    public func addToWatchlist(itemID: String) async throws -> UserMarkResponse {
        try await send(
            method: "PUT",
            path: "/api/v1/users/me/watchlist/\(encodePathSegment(itemID))",
            authenticated: true
        )
    }

    public func removeFromWatchlist(itemID: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/users/me/watchlist/\(encodePathSegment(itemID))",
            authenticated: true
        )
    }

    public func favorites(limit: Int = 50, offset: Int = 0) async throws -> ListItemsResponse {
        try await send(
            method: "GET",
            path: "/api/v1/users/me/favorites",
            queryItems: [
                .init(name: "limit", value: String(min(200, max(1, limit)))),
                .init(name: "offset", value: String(max(0, offset)))
            ],
            authenticated: true
        )
    }

    @discardableResult
    public func addToFavorites(itemID: String) async throws -> UserMarkResponse {
        try await send(
            method: "PUT",
            path: "/api/v1/users/me/favorites/\(encodePathSegment(itemID))",
            authenticated: true
        )
    }

    public func removeFromFavorites(itemID: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/users/me/favorites/\(encodePathSegment(itemID))",
            authenticated: true
        )
    }

    // MARK: - 6. Search & Local Discover

    public func search(
        query: String,
        libraryID: String? = nil,
        limit: Int = 50
    ) async throws -> (series: [SeriesSummaryDTO], items: [MediaItemSummaryDTO]) {
        async let seriesResult = series(query: SeriesListQuery(libraryID: libraryID, query: query))
        async let itemsResult = items(query: MediaListQuery(libraryID: libraryID, query: query, limit: limit))
        let (foundSeries, foundItems) = try await (seriesResult, itemsResult)
        let seriesKeys = Set(foundSeries.map { "\($0.libraryID)::\($0.title.lowercased())" })
        let filteredItems = foundItems.items.filter { item in
            if item.kind == "episode", let st = item.seriesTitle, !st.isEmpty {
                return !seriesKeys.contains("\(item.libraryID)::\(st.lowercased())")
            }
            return true
        }
        return (foundSeries, filteredItems)
    }

    public enum LocalDiscoverKind: String, Sendable, Hashable {
        case genre
        case person
        case studio
    }

    /// One answer of `discoverLocal`: every series (with the first page only) and a page of the rest.
    public struct LocalDiscoverPage: Sendable {
        public let series: [SeriesSummaryDTO]
        public let items: [MediaItemSummaryDTO]
        /// Where the next page starts; nil at the end of the list.
        public let nextOffset: Int?
    }

    /// Titles of one genre, person or studio across the libraries. Series come whole with the page
    /// at offset 0; episodes are left out, since their series stands for them.
    public func discoverLocal(
        kind: LocalDiscoverKind,
        value: String,
        sort: String = "title",
        limit: Int = 50,
        offset: Int = 0
    ) async throws -> LocalDiscoverPage {
        var seriesQuery = SeriesListQuery(sort: sort)
        var itemQuery = MediaListQuery(standalone: true, sort: sort, limit: limit, offset: offset)
        switch kind {
        case .genre:
            seriesQuery.genre = value
            itemQuery.genre = value
        case .person:
            seriesQuery.person = value
            itemQuery.person = value
        case .studio:
            seriesQuery.studio = value
            itemQuery.studio = value
        }
        async let seriesResult = offset == 0 ? series(query: seriesQuery) : []
        async let itemsResult = items(query: itemQuery)
        let (foundSeries, foundItems) = try await (seriesResult, itemsResult)
        let filteredItems = foundItems.items.filter { $0.kind != "episode" }
        let end = offset + foundItems.items.count
        let nextOffset = foundItems.items.isEmpty || end >= foundItems.total ? nil : end

        // Workaround for Lune servers whose Go `json.Marshal` HTML-escaped `&`, `<`, or `>`
        // as `\u0026` / `\u003c` / `\u003e` inside `genres_json`, causing server-side `LIKE`
        // filters for genres like "Action & Adventure" or "Sci-Fi & Fantasy" to return empty.
        if offset == 0,
           foundItems.total == 0,
           foundSeries.isEmpty,
           kind == .genre,
           value.contains(where: { $0 == "&" || $0 == "<" || $0 == ">" }) {
            let trimmedTarget = value.trimmingCharacters(in: .whitespacesAndNewlines)
            async let allSeriesResult = series(query: SeriesListQuery(sort: sort))
            async let allItemsResult = items(query: MediaListQuery(standalone: true, sort: sort, limit: 200))
            let (allSeries, allItems) = try await (allSeriesResult, allItemsResult)

            let matchedSeries = allSeries.filter { s in
                (s.genres ?? []).contains { $0.caseInsensitiveCompare(trimmedTarget) == .orderedSame }
            }
            let matchedItems = allItems.items.filter { item in
                guard (item.genres ?? []).contains(where: { $0.caseInsensitiveCompare(trimmedTarget) == .orderedSame }) else {
                    return false
                }
                return item.kind != "episode"
            }
            return LocalDiscoverPage(series: matchedSeries, items: matchedItems, nextOffset: nil)
        }

        return LocalDiscoverPage(series: foundSeries, items: filteredItems, nextOffset: nextOffset)
    }

    // MARK: - 7. User Profile & Preferences

    public enum ChangePasswordError: Error {
        case wrongPassword
    }

    private struct ChangePasswordBody: Encodable, Sendable {
        let currentPassword: String
        let newPassword: String

        enum CodingKeys: String, CodingKey {
            case currentPassword = "current_password"
            case newPassword = "new_password"
        }
    }

    private struct ChangePasswordAnswer: Decodable, Sendable {}

    /// Changes the signed-in person's password. The server signs out their other devices and keeps
    /// this one. Throws `ChangePasswordError.wrongPassword` when `current` isn't their password.
    public func changePassword(current: String, new: String) async throws {
        do {
            let _: ChangePasswordAnswer = try await send(
                method: "POST",
                path: "/api/v1/users/me/password",
                body: ChangePasswordBody(currentPassword: current, newPassword: new),
                authenticated: true
            )
        } catch let error as LuneAPIError where error.isWrongPassword {
            throw ChangePasswordError.wrongPassword
        }
    }

    public func userProfile() async throws -> UserProfileDTO {
        try await send(method: "GET", path: "/api/v1/users/me", authenticated: true)
    }

    public func updateProfile(
        displayName: String? = nil,
        avatarIcon: String? = nil,
        preferences: UserPreferences? = nil
    ) async throws -> UserProfileDTO {
        try await send(
            method: "PATCH",
            path: "/api/v1/users/me",
            body: UpdateSelfProfileRequest(
                displayName: displayName,
                avatarIcon: avatarIcon,
                preferences: preferences
            ),
            authenticated: true
        )
    }

    public func updateMyAvatarIcon(_ icon: String) async throws -> UserProfileDTO {
        try await updateProfile(avatarIcon: icon)
    }

    // MARK: - 8. Playback

    public func negotiatePlayback(
        itemID: String,
        capabilities: ClientCapabilities
    ) async throws -> PlaybackPlan {
        try await send(
            method: "POST",
            path: "/api/v1/items/\(encodePathSegment(itemID))/playback",
            body: capabilities,
            authenticated: true
        )
    }

    public func getProgress(itemID: String) async throws -> ProgressDTO {
        try await send(
            method: "GET",
            path: "/api/v1/items/\(encodePathSegment(itemID))/progress",
            authenticated: true
        )
    }

    /// Asks the server why a stream ended at `positionMS`, on the stream's own signed address.
    /// nil unless it has proven a fault: it isn't sure, takes too long, or is too old to know.
    public func streamFailure(streamPath: String, positionMS: Int64, timeout: TimeInterval = 5) async -> StreamFailure? {
        guard let url = resolveURL(streamPath) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(String(max(0, positionMS)), forHTTPHeaderField: "X-Lune-Explain-At")
        // An older server answers with the film itself: ask for one byte, and read none.
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let prepared = withAirlockHeader(request)
        let session = session
        return await withTaskGroup(of: StreamFailure?.self) { group in
            group.addTask {
                guard let (bytes, response) = try? await session.bytes(for: prepared) else { return nil }
                bytes.task.cancel()
                return StreamFailure(header: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Lune-Stream-Failure"))
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let answer = await group.next() ?? nil
            group.cancelAll()
            return answer
        }
    }

    /// Fetches a signed HLS playlist as UTF-8 text without Bearer headers (same contract as the
    /// player) so `negotiateOnTitleClock` can distinguish VOD remux playlists from EVENT fallbacks.
    internal func fetchHLSPlaylistText(url: URL, timeout: TimeInterval = 10) async -> String? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let prepared = withAirlockHeader(request)
        let session = session
        return await withTaskGroup(of: String?.self) { group in
            group.addTask {
                guard let (data, response) = try? await session.data(for: prepared),
                      let http = response as? HTTPURLResponse,
                      (200 ... 299).contains(http.statusCode) else {
                    return nil
                }
                return String(data: data, encoding: .utf8)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let answer = await group.next() ?? nil
            group.cancelAll()
            return answer
        }
    }

    @discardableResult
    public func updateProgress(
        itemID: String,
        positionMS: Int64,
        completed: Bool? = nil,
        sessionID: String? = nil
    ) async throws -> ProgressDTO {
        try await send(
            method: "PUT",
            path: "/api/v1/items/\(encodePathSegment(itemID))/progress",
            body: UpdateProgressRequest(
                positionMS: max(0, positionMS),
                completed: completed,
                sessionID: sessionID
            ),
            authenticated: true
        )
    }

    public func clearProgress(itemID: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/items/\(encodePathSegment(itemID))/progress",
            authenticated: true
        )
    }

    /// Hides the episode's series from Next Up until the user plays one of its episodes again
    /// (`DELETE /api/v1/playback/next-up/{id}`; a no-op for non-episodes).
    public func hideNextUp(itemID: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/playback/next-up/\(encodePathSegment(itemID))",
            authenticated: true
        )
    }

    public func nextEpisode(itemID: String) async throws -> MediaItemSummaryDTO? {
        let response: NextEpisodeResponse = try await send(
            method: "GET",
            path: "/api/v1/items/\(encodePathSegment(itemID))/next",
            authenticated: true
        )
        return response.nextItem
    }

    public func stopPlaybackSession(sessionID: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/playback/sessions/\(encodePathSegment(sessionID))",
            authenticated: true
        )
    }

    /// Fetches a signed WebVTT subtitle file (no Bearer auth needed; HMAC token in path authorizes access).
    public func fetchSubtitleVTT(path: String, startOffsetSec: Int? = nil) async throws -> String {
        let request = try makeSubtitleRequest(path: path, startOffsetSec: startOffsetSec)
        let (data, response) = try await executeDataRequest(request)
        guard (200..<300).contains(response.statusCode) else {
            throw LuneAPIError.from(response: response, data: data)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Streams a signed WebVTT subtitle track incrementally, yielding parsed `[WebVTTCue]` batches
    /// as complete cue blocks arrive over chunked HTTP so embedded MKV subtitles display within ~1s.
    public func streamSubtitleCues(
        path: String,
        startOffsetSec: Int? = nil
    ) throws -> AsyncThrowingStream<[WebVTTCue], Error> {
        let request = try makeSubtitleRequest(path: path, startOffsetSec: startOffsetSec)
        let urlSession = self.session

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await urlSession.bytes(for: request)
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw LuneAPIError.invalidResponse
                    }
                    guard (200..<300).contains(httpResponse.statusCode) else {
                        var errorBytes: [UInt8] = []
                        errorBytes.reserveCapacity(1024)
                        for try await byte in bytes {
                            if errorBytes.count < 4096 {
                                errorBytes.append(byte)
                            } else {
                                break
                            }
                        }
                        throw LuneAPIError.from(response: httpResponse, data: Data(errorBytes))
                    }

                    var blockBytes: [UInt8] = []
                    blockBytes.reserveCapacity(512)
                    var currentLineBytes: [UInt8] = []
                    currentLineBytes.reserveCapacity(128)

                    func flushBlock() {
                        guard !blockBytes.isEmpty else { return }
                        if let text = String(bytes: blockBytes, encoding: .utf8) {
                            let parsed = WebVTTParser.parse(text)
                            if !parsed.isEmpty {
                                continuation.yield(parsed)
                            }
                        }
                        blockBytes.removeAll(keepingCapacity: true)
                    }

                    for try await byte in bytes {
                        if Task.isCancelled {
                            continuation.finish()
                            return
                        }
                        if byte == 0x0D { // '\r'
                            continue
                        }
                        if byte == 0x0A { // '\n'
                            if currentLineBytes.isEmpty {
                                flushBlock()
                            } else {
                                blockBytes.append(contentsOf: currentLineBytes)
                                blockBytes.append(0x0A)
                                currentLineBytes.removeAll(keepingCapacity: true)
                            }
                        } else {
                            currentLineBytes.append(byte)
                        }
                    }

                    if !currentLineBytes.isEmpty {
                        blockBytes.append(contentsOf: currentLineBytes)
                        currentLineBytes.removeAll(keepingCapacity: true)
                    }
                    flushBlock()
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func makeSubtitleRequest(path: String, startOffsetSec: Int?) throws -> URLRequest {
        guard var url = resolveURL(path) else {
            throw LuneAPIError.invalidServerURL(path)
        }
        if let startOffsetSec, startOffsetSec > 0,
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var items = components.queryItems ?? []
            items.append(.init(name: "start", value: String(startOffsetSec)))
            components.queryItems = items
            if let updated = components.url {
                url = updated
            }
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 300
        request.setValue("text/vtt, text/plain;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        return withAirlockHeader(request)
    }

    // MARK: - 9. Media Requests

    public func discoverRequests(query: DiscoverQuery = DiscoverQuery()) async throws -> DiscoverResult {
        try await send(
            method: "GET",
            path: "/api/v1/requests/discover",
            queryItems: query.queryItems(),
            authenticated: true
        )
    }

    public func listRequests(
        scope: String? = nil,
        status: String? = nil,
        limit: Int = 100,
        offset: Int = 0
    ) async throws -> ListRequestsResponse {
        var items: [URLQueryItem] = [.init(name: "limit", value: String(min(200, max(1, limit))))]
        if let scope, !scope.isEmpty { items.append(.init(name: "scope", value: scope)) }
        if let status, !status.isEmpty { items.append(.init(name: "status", value: status)) }
        if offset > 0 { items.append(.init(name: "offset", value: String(offset))) }
        return try await send(
            method: "GET",
            path: "/api/v1/requests",
            queryItems: items,
            authenticated: true
        )
    }

    public func createRequest(
        mediaType: String,
        tmdbID: Int,
        isAnime: Bool? = nil
    ) async throws -> MediaRequestDTO {
        try await send(
            method: "POST",
            path: "/api/v1/requests",
            body: CreateRequestPayload(mediaType: mediaType, tmdbID: tmdbID, isAnime: isAnime),
            authenticated: true
        )
    }

    public func deleteRequest(id: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/requests/\(encodePathSegment(id))",
            authenticated: true
        )
    }

    private struct EmptyBody: Encodable, Sendable {}

    private struct DeclineBody: Encodable, Sendable {
        let note: String?
    }

    /// Admins only: the server answers 403 to anyone else.
    public func approveRequest(id: String) async throws -> MediaRequestDTO {
        try await send(
            method: "POST",
            path: "/api/v1/admin/requests/\(encodePathSegment(id))/approve",
            body: EmptyBody(),
            authenticated: true
        )
    }

    /// Admins only. `note` is shown to the person who asked.
    public func declineRequest(id: String, note: String? = nil) async throws -> MediaRequestDTO {
        try await send(
            method: "POST",
            path: "/api/v1/admin/requests/\(encodePathSegment(id))/decline",
            body: DeclineBody(note: note),
            authenticated: true
        )
    }

    // MARK: - 10. Collections

    public func listCollections(
        query: String? = nil,
        limit: Int = 50,
        offset: Int = 0
    ) async throws -> ListCollectionsResponse {
        var items: [URLQueryItem] = [
            .init(name: "limit", value: String(min(200, max(1, limit)))),
            .init(name: "offset", value: String(max(0, offset)))
        ]
        if let query, !query.isEmpty {
            items.append(.init(name: "q", value: query))
        }
        return try await send(
            method: "GET",
            path: "/api/v1/collections",
            queryItems: items,
            authenticated: true
        )
    }

    public func getCollection(id: String) async throws -> CollectionDetailDTO {
        try await send(
            method: "GET",
            path: "/api/v1/collections/\(encodePathSegment(id))",
            authenticated: true
        )
    }

    // MARK: - 11. Household Profiles & PIN

    public func listProfiles() async throws -> [ProfileSummaryDTO] {
        let response: ProfilesListResponse = try await send(
            method: "GET",
            path: "/api/v1/profiles",
            authenticated: true
        )
        return response.profiles
    }

    public func createProfile(
        _ request: CreateProfileRequest
    ) async throws -> ProfileSummaryDTO {
        try await send(
            method: "POST",
            path: "/api/v1/profiles",
            body: request,
            authenticated: true
        )
    }

    public func updateProfile(
        id: String,
        _ request: UpdateProfileRequest
    ) async throws -> ProfileSummaryDTO {
        try await send(
            method: "PATCH",
            path: "/api/v1/profiles/\(encodePathSegment(id))",
            body: request,
            authenticated: true
        )
    }

    public func deleteProfile(id: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/profiles/\(encodePathSegment(id))",
            authenticated: true
        )
    }

    public func switchProfile(
        profileID: String,
        pin: String? = nil,
        password: String? = nil,
        clientKind: String = "app",
        clientName: String? = nil
    ) async throws -> SwitchProfileResponse {
        let token: SwitchProfileResponse = try await send(
            method: "POST",
            path: "/api/v1/profiles/switch",
            body: SwitchProfileRequest(
                profileID: profileID,
                pin: pin,
                password: password,
                clientKind: clientKind,
                clientName: clientName
            ),
            authenticated: true
        )
        await applyTokenResponse(token)
        return token
    }

    public func setPin(
        pin: String,
        currentPassword: String? = nil,
        currentPIN: String? = nil
    ) async throws -> SetPINResponse {
        try await send(
            method: "PUT",
            path: "/api/v1/users/me/pin",
            body: SetPINRequest(
                pin: pin,
                currentPassword: currentPassword,
                currentPIN: currentPIN
            ),
            authenticated: true
        )
    }

    // MARK: - 12. Watch-State Import & Export

    public func exportWatchState() async throws -> WatchStateExport {
        try await send(
            method: "GET",
            path: "/api/v1/users/me/watch-state/export",
            authenticated: true
        )
    }

    public func importWatchState(
        _ request: ImportWatchStateRequest
    ) async throws -> ImportWatchStateResult {
        try await send(
            method: "POST",
            path: "/api/v1/users/me/import/watch-state",
            body: request,
            authenticated: true
        )
    }

    public func testImportConnection(
        _ request: TestImportConnectionRequest
    ) async throws -> TestImportConnectionResult {
        try await send(
            method: "POST",
            path: "/api/v1/users/me/import/test",
            body: request,
            authenticated: true
        )
    }

    // MARK: - 13. Watch Together

    /// `GET /api/v1/together`: the room this session is in (if any) and household rooms to join.
    public func togetherOverview() async throws -> TogetherOverview {
        try await send(method: "GET", path: "/api/v1/together", authenticated: true)
    }

    /// `POST /api/v1/together`: starts a room for `itemID` in the lobby at `startPositionMS`, with
    /// this session as host.
    public func createTogetherRoom(
        itemID: String,
        startPositionMS: Int64 = 0,
        controlMode: TogetherControlMode? = nil,
        waitForAll: Bool? = nil
    ) async throws -> TogetherRoomResponse {
        try await send(
            method: "POST",
            path: "/api/v1/together",
            body: CreateTogetherRoomRequest(
                itemID: itemID,
                startPositionMS: max(0, startPositionMS),
                controlMode: controlMode,
                waitForAll: waitForAll
            ),
            authenticated: true
        )
    }

    /// `POST /api/v1/together/join`. The code is normalized (`abc-def` → `ABCDEF`) first.
    public func joinTogetherRoom(code: String) async throws -> TogetherRoomResponse {
        try await send(
            method: "POST",
            path: "/api/v1/together/join",
            body: JoinTogetherRoomRequest(code: TogetherCode.normalize(code)),
            authenticated: true
        )
    }

    /// `GET /api/v1/together/{id}` (members only).
    public func togetherRoom(id: String) async throws -> TogetherRoomResponse {
        try await send(
            method: "GET",
            path: "/api/v1/together/\(encodePathSegment(id))",
            authenticated: true
        )
    }

    /// `PATCH /api/v1/together/{id}` (host only). Nil fields are unchanged.
    public func updateTogetherRoom(
        id: String,
        controlMode: TogetherControlMode? = nil,
        waitForAll: Bool? = nil,
        locked: Bool? = nil
    ) async throws -> TogetherRoom {
        try await send(
            method: "PATCH",
            path: "/api/v1/together/\(encodePathSegment(id))",
            body: UpdateTogetherRoomRequest(controlMode: controlMode, waitForAll: waitForAll, locked: locked),
            authenticated: true
        )
    }

    /// `POST /api/v1/together/{id}/control`: play, pause (optionally at this client's exact frame),
    /// seek, or change the item for everyone.
    public func controlTogetherRoom(
        id: String,
        action: TogetherControlAction,
        positionMS: Int64? = nil,
        itemID: String? = nil,
        baseSeq: UInt64? = nil
    ) async throws -> TogetherRoom {
        try await send(
            method: "POST",
            path: "/api/v1/together/\(encodePathSegment(id))/control",
            body: TogetherControlRequest(
                action: action,
                positionMS: positionMS.map { max(0, $0) },
                itemID: itemID,
                baseSeq: baseSeq
            ),
            authenticated: true
        )
    }

    /// `POST /api/v1/together/{id}/heartbeat`: reports this player's status, position and the epoch
    /// it has synced to; the ack carries `server_time_ms` for clock-offset estimation.
    public func togetherHeartbeat(
        id: String,
        status: TogetherLocalStatus,
        positionMS: Int64,
        epoch: UInt64,
        playbackFailed: Bool = false
    ) async throws -> TogetherHeartbeatAck {
        try await send(
            method: "POST",
            path: "/api/v1/together/\(encodePathSegment(id))/heartbeat",
            body: TogetherHeartbeatRequest(
                status: status,
                positionMS: max(0, positionMS),
                epoch: epoch,
                playbackFailed: playbackFailed ? true : nil
            ),
            authenticated: true
        )
    }

    /// `DELETE /api/v1/together/{id}/members/{member_id}`: `"me"` leaves; another ID removes that
    /// member (host only).
    public func removeTogetherMember(roomID: String, memberID: String = "me") async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/together/\(encodePathSegment(roomID))/members/\(encodePathSegment(memberID))",
            authenticated: true
        )
    }

    /// `GET /api/v1/together/people`: favourites, companions, household profiles, groups, and invite policy.
    public func togetherPeople() async throws -> TogetherPeople {
        try await send(method: "GET", path: "/api/v1/together/people", authenticated: true)
    }

    /// `POST /api/v1/together/people`: add someone to your favourites by their exact username.
    public func addTogetherPerson(username: String) async throws -> TogetherPerson {
        try await send(
            method: "POST",
            path: "/api/v1/together/people",
            body: AddTogetherPersonRequest(username: username.trimmingCharacters(in: .whitespacesAndNewlines)),
            authenticated: true
        )
    }

    /// `PUT /api/v1/together/people/{user_id}`: mark or unmark someone in your people list as a favourite.
    public func setTogetherFavourite(userID: String, favourite: Bool) async throws {
        try await sendNoContent(
            method: "PUT",
            path: "/api/v1/together/people/\(encodePathSegment(userID))",
            body: SetTogetherFavouriteRequest(favourite: favourite),
            authenticated: true
        )
    }

    /// `POST /api/v1/together/groups`: create a saved group of people to invite together.
    public func createTogetherGroup(name: String, memberIDs: [String]) async throws -> TogetherGroup {
        try await send(
            method: "POST",
            path: "/api/v1/together/groups",
            body: SaveTogetherGroupRequest(name: name.trimmingCharacters(in: .whitespacesAndNewlines), memberIDs: memberIDs),
            authenticated: true
        )
    }

    /// `PATCH /api/v1/together/groups/{id}`: rename a group or replace its members.
    public func updateTogetherGroup(id: String, name: String? = nil, memberIDs: [String]? = nil) async throws -> TogetherGroup {
        try await send(
            method: "PATCH",
            path: "/api/v1/together/groups/\(encodePathSegment(id))",
            body: UpdateTogetherGroupRequest(name: name?.trimmingCharacters(in: .whitespacesAndNewlines), memberIDs: memberIDs),
            authenticated: true
        )
    }

    /// `DELETE /api/v1/together/groups/{id}`.
    public func deleteTogetherGroup(id: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/together/groups/\(encodePathSegment(id))",
            authenticated: true
        )
    }

    /// `PUT /api/v1/together/settings`: choose who may invite you (`everyone`, `favourites`, `nobody`).
    public func setTogetherInvitePolicy(_ policy: TogetherInvitePolicy) async throws {
        try await sendNoContent(
            method: "PUT",
            path: "/api/v1/together/settings",
            body: TogetherSettingsRequest(invitePolicy: policy),
            authenticated: true
        )
    }

    /// `POST /api/v1/together/{id}/invites`: invite people by exact username, user IDs, or group IDs.
    public func inviteToTogetherRoom(
        roomID: String,
        usernames: [String]? = nil,
        userIDs: [String]? = nil,
        groupIDs: [String]? = nil
    ) async throws -> [TogetherInviteResult] {
        let response: TogetherInviteResponse = try await send(
            method: "POST",
            path: "/api/v1/together/\(encodePathSegment(roomID))/invites",
            body: TogetherInviteRequest(usernames: usernames, userIDs: userIDs, groupIDs: groupIDs),
            authenticated: true
        )
        return response.results
    }

    /// `POST /api/v1/together/invites/{room_id}/accept`: join an invited room (even if locked).
    public func acceptTogetherInvite(roomID: String) async throws -> TogetherRoomResponse {
        try await send(
            method: "POST",
            path: "/api/v1/together/invites/\(encodePathSegment(roomID))/accept",
            authenticated: true
        )
    }

    /// `DELETE /api/v1/together/invites/{room_id}`: decline a pending Watch Together invite.
    public func declineTogetherInvite(roomID: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/together/invites/\(encodePathSegment(roomID))",
            authenticated: true
        )
    }

    // MARK: - In-App User Notifications

    /// `GET /api/v1/notifications`: lists the newest in-app notifications for the current user
    /// along with the total unread count.
    public func listUserNotifications(limit: Int = 30) async throws -> UserNotificationsListResponse {
        let clamped = max(1, min(50, limit))
        return try await send(
            method: "GET",
            path: "/api/v1/notifications",
            queryItems: [URLQueryItem(name: "limit", value: String(clamped))],
            authenticated: true
        )
    }

    /// `POST /api/v1/notifications/{id}/read`: marks a single notification read and returns the
    /// remaining unread count.
    @discardableResult
    public func markUserNotificationRead(id: String) async throws -> Int {
        let response: NotificationUnreadCountResponse = try await send(
            method: "POST",
            path: "/api/v1/notifications/\(encodePathSegment(id))/read",
            authenticated: true
        )
        return response.unreadCount
    }

    /// `POST /api/v1/notifications/read-all`: marks all notifications for the current user read.
    @discardableResult
    public func markAllUserNotificationsRead() async throws -> Int {
        let response: NotificationUnreadCountResponse = try await send(
            method: "POST",
            path: "/api/v1/notifications/read-all",
            authenticated: true
        )
        return response.unreadCount
    }

    /// `DELETE /api/v1/notifications/{id}`: dismisses a single notification.
    public func deleteUserNotification(id: String) async throws {
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/notifications/\(encodePathSegment(id))",
            authenticated: true
        )
    }

    /// `DELETE /api/v1/notifications`: clears read notifications, or all notifications when `all` is `true`.
    public func clearUserNotifications(all: Bool = false) async throws {
        let queryItems = all ? [URLQueryItem(name: "all", value: "true")] : []
        try await sendNoContent(
            method: "DELETE",
            path: "/api/v1/notifications",
            queryItems: queryItems,
            authenticated: true
        )
    }

    // MARK: - Private HTTP Pipeline & Coalesced Refresh

    private func applyTokenResponse(_ token: TokenResponse) async {
        let creds = StoredCredentials(
            serverURL: baseURL,
            sessionID: token.sessionID,
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: token.expiresAt
        )
        await setCredentials(creds)
    }

    private func performCoalescedRefresh(expectedRefreshToken: String) async throws -> TokenResponse {
        if let existingTask = refreshTask {
            return try await existingTask.value
        }

        let task = Task<TokenResponse, Error> {
            guard self.credentialsForCurrentServer?.refreshToken == expectedRefreshToken else {
                throw LuneAPIError.unauthenticated
            }
            let response: TokenResponse = try await self.sendUnauthenticatedRefresh(refreshToken: expectedRefreshToken)
            // Signed out, or on to another server, while this was on its way: not to be brought back.
            guard self.credentialsForCurrentServer?.refreshToken == expectedRefreshToken else {
                throw LuneAPIError.unauthenticated
            }
            await self.applyTokenResponse(response)
            return response
        }
        refreshTask = task

        do {
            let result = try await task.value
            refreshTask = nil
            return result
        } catch {
            refreshTask = nil
            if let apiError = error as? LuneAPIError, apiError.httpStatus == 401,
               credentialsForCurrentServer?.refreshToken == expectedRefreshToken {
                await setCredentials(nil)
                onSessionInvalidated?()
            }
            throw error
        }
    }

    private func sendUnauthenticatedRefresh(refreshToken: String) async throws -> TokenResponse {
        let request = try buildRequest(
            method: "POST",
            path: "/api/v1/auth/refresh",
            queryItems: [],
            body: RefreshRequest(refreshToken: refreshToken),
            bearerToken: nil
        )
        let (data, response) = try await executeDataRequest(request)
        guard (200..<300).contains(response.statusCode) else {
            throw LuneAPIError.from(response: response, data: data)
        }
        do {
            return try decoder.decode(TokenResponse.self, from: data)
        } catch {
            throw LuneAPIError.decodingError(error.localizedDescription)
        }
    }

    private func send<Response: Decodable & Sendable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        authenticated: Bool,
        isDeviceTokenPoll: Bool = false
    ) async throws -> Response {
        let (data, _) = try await performRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: nil,
            authenticated: authenticated,
            isDeviceTokenPoll: isDeviceTokenPoll
        )
        return try await Self.decodeOffActor(Response.self, from: data, using: decoder)
    }

    private func send<Body: Encodable, Response: Decodable & Sendable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Body,
        authenticated: Bool,
        isDeviceTokenPoll: Bool = false
    ) async throws -> Response {
        let bodyData = try encoder.encode(body)
        let (data, _) = try await performRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: bodyData,
            authenticated: authenticated,
            isDeviceTokenPoll: isDeviceTokenPoll
        )
        return try await Self.decodeOffActor(Response.self, from: data, using: decoder)
    }

    /// Decodes on the concurrent pool instead of the actor, so large list payloads from
    /// parallel requests (Home shelves, library pages) don't queue behind each other's decode
    /// or block token/URL lookups. `JSONDecoder` is safe to share across threads.
    @concurrent
    private nonisolated static func decodeOffActor<T: Decodable & Sendable>(
        _ type: T.Type,
        from data: Data,
        using decoder: JSONDecoder
    ) async throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw LuneAPIError.decodingError(error.localizedDescription)
        }
    }

    private func sendNoContent(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        authenticated: Bool
    ) async throws {
        _ = try await performRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: nil,
            authenticated: authenticated,
            isDeviceTokenPoll: false
        )
    }

    private func sendNoContent<Body: Encodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Body,
        authenticated: Bool
    ) async throws {
        let encoded = try encoder.encode(body)
        _ = try await performRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: encoded,
            authenticated: authenticated,
            isDeviceTokenPoll: false
        )
    }

    private func performRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem],
        bodyData: Data?,
        authenticated: Bool,
        isDeviceTokenPoll: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        var tokenUsed: String?
        var refreshTokenAtAttempt: String?

        if authenticated {
            tokenUsed = try await validAccessToken(forceRefresh: false)
            refreshTokenAtAttempt = credentials?.refreshToken
        }

        let request = try buildRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: bodyData,
            bearerToken: tokenUsed
        )

        let (data, response) = try await executeDataRequest(request)

        // A wrong password in the request is not an old sign-in: refreshing and sending it again would
        // count as a second wrong try.
        let isWrongPassword = response.statusCode == 401 && LuneAPIError.isWrongPassword(data)
        // A PIN / owner-approval 401 is answered by the user, not by refreshing tokens.
        let isPINChallenge = response.statusCode == 401 && (
            LuneAPIError.profileAuthChallenge(in: response) != nil
            || response.value(forHTTPHeaderField: "X-Lune-PIN-Required")?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() == "true"
        )

        if authenticated, response.statusCode == 401, !isPINChallenge, !isWrongPassword, let creds = credentialsForCurrentServer {
            let newToken: String
            if let existingRefresh = refreshTokenAtAttempt, existingRefresh != creds.refreshToken {
                // Another concurrent request already rotated the tokens.
                newToken = creds.accessToken
            } else {
                let refreshed = try await performCoalescedRefresh(expectedRefreshToken: creds.refreshToken)
                newToken = refreshed.accessToken
            }

            let retryRequest = try buildRequest(
                method: method,
                path: path,
                queryItems: queryItems,
                bodyData: bodyData,
                bearerToken: newToken
            )
            let (retryData, retryResponse) = try await executeDataRequest(retryRequest)
            guard (200..<300).contains(retryResponse.statusCode) else {
                throw LuneAPIError.from(response: retryResponse, data: retryData, isDeviceTokenPoll: isDeviceTokenPoll)
            }
            return (retryData, retryResponse)
        }

        guard (200..<300).contains(response.statusCode) else {
            throw LuneAPIError.from(response: response, data: data, isDeviceTokenPoll: isDeviceTokenPoll)
        }
        return (data, response)
    }

    private func buildRequest<Body: Encodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem],
        body: Body,
        bearerToken: String?
    ) throws -> URLRequest {
        let data = try encoder.encode(body)
        return try buildRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: data,
            bearerToken: bearerToken
        )
    }

    private func buildRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem],
        bodyData: Data?,
        bearerToken: String?
    ) throws -> URLRequest {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard var components = URLComponents(string: baseURL.absoluteString + normalizedPath) else {
            throw LuneAPIError.invalidServerURL(baseURL.absoluteString + normalizedPath)
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw LuneAPIError.invalidServerURL(baseURL.absoluteString + normalizedPath)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if normalizedPath == Self.systemInfoPath {
            // The first thing asked at launch: a server that is off shouldn't hold the splash a minute.
            request.timeoutInterval = 12
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bodyData {
            request.httpBody = bodyData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let bearerToken, isSameOrigin(url) {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Every request the client sends goes through here, which is where the Airlock token is
    /// attached (same origin only, never on `/_airlock/pair` or stream passes) and where Airlock's
    /// plain 404 triggers an admission probe.
    private func executeDataRequest(
        _ request: URLRequest,
        probingAdmission: Bool = false
    ) async throws -> (Data, HTTPURLResponse) {
        let request = withAirlockHeader(request)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch where error.isCancellation {
            throw CancellationError()
        } catch {
            throw LuneAPIError.networkError(error.plainMessage ?? PlainMessages.cannotReachServer)
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LuneAPIError.invalidResponse
        }
        // Airlock's `410` + `X-Lune-Airlock-Error: device_revoked` is definitive: delete the token
        // here, once, whichever request saw it first, and report the device as removed.
        if LuneAPIError.isAirlockDeviceRevoked(httpResponse, data: data) {
            noteAirlockDeviceRevoked(token: request.value(forHTTPHeaderField: AirlockHeader.token))
            throw LuneAPIError.airlockDeviceRevoked
        }
        if !probingAdmission,
           let url = request.url, isSameOrigin(url),
           url.path.hasPrefix("/api/"),
           // `systemInfo()` callers (launch, connect) handle a 404 there themselves.
           url.path != "/api/v1/system/info",
           LuneAPIError.isPlainNotFound(status: httpResponse.statusCode, data: data) {
            noteSuspectedAirlockRejection()
        }
        return (data, httpResponse)
    }

    private func encodePathSegment(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? segment
    }
}
