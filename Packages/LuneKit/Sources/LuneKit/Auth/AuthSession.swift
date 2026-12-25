import Foundation
import Observation

/// Why the app is asking for an Airlock pairing code.
public enum AirlockPairingReason: Sendable, Equatable {
    /// The server's public address answers 404 to unpaired devices: it runs Airlock.
    case required
    /// This device used to be paired, but the server no longer admits it (revoked by an admin,
    /// its user was disabled, or it went unused for 400 days).
    case deviceRemoved
    /// The server admin turned the pending request down.
    case approvalDenied
}

public struct AirlockPairingPrompt: Sendable, Equatable {
    public let serverURL: URL
    public let reason: AirlockPairingReason

    public init(serverURL: URL, reason: AirlockPairingReason) {
        self.serverURL = serverURL
        self.reason = reason
    }
}

@Observable
@MainActor
public final class AuthSession {
    public enum State: Sendable, Equatable {
        case loading
        case disconnected
        /// Signed in, but the saved server doesn't answer. The sign-in is kept: `retryConnection()`
        /// carries on where it left off once the server is back.
        case unreachable(URL)
        case needsSetup(SystemInfo)
        case signedOut(SystemInfo?)
        case pairing(DeviceStartResponse, SystemInfo?)
        /// The server is behind Airlock and this device needs a pairing code before it can see it.
        case airlockPairing(AirlockPairingPrompt)
        /// Paired with Airlock, waiting for the server admin to approve this device.
        case airlockPendingApproval(URL)
        case totpEnrollmentRequired(UserDTO)
        case signedIn(UserDTO)
    }

    @ObservationIgnored private var isConnectingToSavedServer = false
    /// Settings changes not saved yet, oldest first (`changePreferences`).
    @ObservationIgnored var pendingPreferenceChanges: [PendingPreferenceChange] = []
    @ObservationIgnored var preferenceSave: Task<Void, Error>?
    public private(set) var state: State = .loading
    public private(set) var serverURL: URL?
    public private(set) var systemInfo: SystemInfo?
    public private(set) var currentUser: UserDTO?
    public private(set) var currentSession: SessionDTO?
    public private(set) var lastError: String?
    /// This device's Airlock admission to the current server (nil on LAN / servers without Airlock).
    public private(set) var airlockDevice: AirlockCredential?

    public let client: LuneClient
    /// Runs before this session's server-side session is ended (sign out), while its tokens are
    /// still valid, e.g. to leave a Watch Together room. Server-side state keyed by the session
    /// can't be cleaned up once the tokens are gone.
    public var willEndServerSession: (@MainActor () async -> Void)?
    /// Runs once a profile switch has succeeded, before the new profile shows: drop what belongs
    /// to the old one. The server has already ended the old sign-in, so nothing can be sent for it.
    public var didSwitchProfile: (@MainActor () async -> Void)?
    private let tokenStore: TokenStore
    private var pollingTask: Task<Void, Never>?

    public init(
        client: LuneClient? = nil,
        tokenStore: TokenStore = KeychainTokenStore()
    ) {
        self.tokenStore = tokenStore
        if let client {
            self.client = client
        } else {
            let placeholderURL = URL(string: "http://localhost:5863")!
            self.client = LuneClient(baseURL: placeholderURL, tokenStore: tokenStore)
        }
    }

    public var canAccessRequests: Bool {
        guard let systemInfo, systemInfo.requestsEnabled, let user = currentUser else {
            return false
        }
        if user.isKids && !user.canRequest {
            return false
        }
        return user.isAdmin || user.canRequest
    }

    public var collectionsEnabled: Bool {
        systemInfo?.collectionsEnabled ?? false
    }

    /// Whether in-app notifications are enabled in the current user's preferences (default `true`).
    public var notificationsEnabled: Bool {
        currentUser?.preferences.isNotificationsEnabled ?? true
    }

    public var availableRatingSources: [RatingSource] {
        systemInfo?.availableRatingSources ?? RatingSource.defaultAvailableSources
    }

    /// Ordered rating sources that are both available on the server and enabled in the current user's preferences.
    public var activeRatingSources: [RatingSource] {
        RatingSource.active(
            enabled: currentUser?.preferences.effectiveRatingSources ?? RatingSource.defaultSources,
            available: availableRatingSources
        )
    }

    /// The first selected source: the only one the server's minimum-rating filter and rating sort
    /// use (titles without it are filtered out or sort last; the TMDB fallback is display-only).
    public var primaryRatingSource: RatingSource {
        activeRatingSources.first ?? .tmdb
    }

    public var pairingOriginURL: URL? {
        guard let serverURL else { return nil }
        return systemInfo?.canonicalPairingOrigin(fallback: serverURL) ?? serverURL
    }

    public var pairingWebURL: URL? {
        guard let origin = pairingOriginURL else { return nil }
        return URL(string: origin.absoluteString + "/pair")
    }

    /// Bootstraps session from Keychain on app launch.
    public func bootstrap() async {
        state = .loading
        lastError = nil

        await client.setSessionInvalidatedHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.currentUser = nil
                self.currentSession = nil
                self.state = .signedOut(self.systemInfo)
            }
        }

        await client.setAirlockAdmissionLostHandler { [weak self] hadCredential in
            Task { @MainActor [weak self] in
                self?.handleAirlockAdmissionLost(hadCredential: hadCredential)
            }
        }

        await connectToSavedServer()
    }

    /// Tries the saved server again from `.unreachable`, without going back to the launch screen.
    public func retryConnection() async {
        guard case .unreachable = state, !isConnectingToSavedServer else { return }
        await connectToSavedServer()
    }

    /// Keeps trying while the "can't reach your server" screen is up. Run it from the screen's
    /// `.task`: it stops when that is cancelled or the state moves on.
    public func waitForServer(initialDelay: Double = 5, maxDelay: Double = 30) async {
        var delaySeconds = initialDelay
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled, case .unreachable = state else { return }
            await retryConnection()
            delaySeconds = min(delaySeconds * 1.5, maxDelay)
        }
    }

    /// Leaves the "can't reach your server" screen for the server-address screen. Nothing is signed
    /// out: connecting to the same server again carries on, and another server replaces it.
    public func leaveUnreachableServer() {
        guard case .unreachable = state else { return }
        lastError = nil
        state = .disconnected
    }

    private func connectToSavedServer() async {
        isConnectingToSavedServer = true
        defer { isConnectingToSavedServer = false }

        let storedCreds = await client.loadStoredCredentials()
        // The person may have moved to the server-address screen while this ran.
        let startedUnreachable = if case .unreachable = state { true } else { false }
        func hasMovedOn() -> Bool {
            guard startedUnreachable else { return false }
            if case .unreachable = state { return false }
            return true
        }
        let savedURL: URL?
        if let credURL = storedCreds?.serverURL {
            savedURL = credURL
        } else {
            savedURL = await tokenStore.loadServerURL()
        }

        guard let url = savedURL else {
            serverURL = nil
            state = .disconnected
            return
        }

        serverURL = url
        await client.setBaseURL(url)
        await refreshAirlockDevice()

        do {
            let info = try await client.systemInfo()
            if hasMovedOn() { return }
            systemInfo = info
            lastError = nil
            if info.setupRequired {
                state = .needsSetup(info)
                return
            }
            if storedCreds == nil, let device = airlockDevice, let code = device.pendingSignInCode {
                // Approved while the app was closed: finish the one-code sign-in.
                await completeAirlockSignIn(code: code, clientName: device.label)
                return
            }
            if storedCreds != nil {
                try await hydrateCurrentUser()
            } else {
                state = .signedOut(info)
            }
        } catch LuneAPIError.airlockDeviceRevoked {
            await requireAirlockPairing(at: url, removed: true)
        } catch let error as LuneAPIError where error.isPlainNotFound {
            await requireAirlockPairing(at: url)
        } catch LuneAPIError.airlockPendingApproval {
            state = .airlockPendingApproval(url)
        } catch {
            if hasMovedOn() { return }
            lastError = error.plainMessage
            let status = (error as? LuneAPIError)?.httpStatus
            if status == 401 {
                await client.setCredentials(nil)
                state = .signedOut(systemInfo)
            } else if storedCreds == nil {
                state = .disconnected
            } else if Self.turnsSignInAway(error) {
                state = .signedOut(systemInfo)
            } else {
                state = .unreachable(url)
            }
        }
    }

    /// Validates a user-entered server URL (`/healthz` + `/api/v1/system/info`) and transitions state.
    /// Airlock's plain-text 404 from `system/info` means the address is behind Airlock and this
    /// device isn't admitted: the state moves to `.airlockPairing` and `nil` is returned.
    @discardableResult
    public func connect(to rawURL: String) async throws -> SystemInfo? {
        lastError = nil
        let parsed = try LuneClient.parseServerURL(rawURL)
        await client.setBaseURL(parsed)
        await refreshAirlockDevice()
        do {
            _ = try? await client.health()
            let info = try await client.systemInfo()
            try? await tokenStore.saveServerURL(parsed)
            self.serverURL = parsed
            self.systemInfo = info
            await dropSignIn(notFor: parsed)
            if await client.currentCredentials() != nil {
                // Still signed in there (the server had been unreachable): carry on.
                if !info.setupRequired {
                    do {
                        try await hydrateCurrentUser()
                        return info
                    } catch let error as LuneAPIError where Self.isAirlockAnswer(error) {
                        throw error
                    } catch where !Self.turnsSignInAway(error) {
                        // A timeout or a fault on the server says nothing about the sign-in.
                        state = .unreachable(parsed)
                        return info
                    } catch {}
                }
                await client.setCredentials(nil)
            }
            if info.setupRequired {
                self.state = .needsSetup(info)
            } else {
                self.state = .signedOut(info)
            }
            return info
        } catch let error as LuneAPIError where error.isPlainNotFound || error == .airlockDeviceRevoked {
            // Airlock's stealth 404 (another site's HTML 404 stays an ordinary error below), or
            // this device's token was removed.
            await dropSignIn(notFor: parsed)
            try? await tokenStore.saveServerURL(parsed)
            serverURL = parsed
            systemInfo = nil
            await requireAirlockPairing(at: parsed, removed: error == .airlockDeviceRevoked)
            return nil
        } catch LuneAPIError.airlockPendingApproval {
            await dropSignIn(notFor: parsed)
            try? await tokenStore.saveServerURL(parsed)
            serverURL = parsed
            systemInfo = nil
            state = .airlockPendingApproval(parsed)
            return nil
        } catch {
            self.lastError = error.plainMessage
            throw error
        }
    }

    /// Another server has answered, so the person has moved: the old sign-in goes.
    private func dropSignIn(notFor url: URL) async {
        guard let creds = await client.currentCredentials(),
              !LuneClient.isSameOrigin(creds.serverURL, as: url) else { return }
        await client.setCredentials(nil)
    }

    /// The server answered and refused the sign-in, rather than failing to answer.
    private static func turnsSignInAway(_ error: Error) -> Bool {
        guard let status = (error as? LuneAPIError)?.httpStatus else { return false }
        return (400..<500).contains(status) && status != 408 && status != 429
    }

    private static func isAirlockAnswer(_ error: LuneAPIError) -> Bool {
        error.isPlainNotFound || error == .airlockDeviceRevoked || error == .airlockPendingApproval
    }

    // MARK: - Airlock

    /// Pairs this device with the server's Airlock using a code from the user's phone, then signs
    /// in with the same code, so the family only ever types one code. If the server needs an
    /// admin's approval first, the state moves to `.airlockPendingApproval` and
    /// `waitForAirlockApproval()` finishes the sign-in once approved. Throws `AirlockPairError`
    /// for a rejected code (the state stays on the pairing screen).
    public func pairWithAirlock(code: String, deviceName: String) async throws {
        guard let serverURL else { throw LuneAPIError.invalidServerURL("") }
        lastError = nil
        let response = try await client.pairAirlockDevice(code: code, deviceName: deviceName)
        await refreshAirlockDevice()
        if response.pending {
            state = .airlockPendingApproval(serverURL)
            return
        }
        await completeAirlockSignIn(code: code, clientName: deviceName)
    }

    /// Polls `GET /api/v1/system/info` while the "waiting for approval" screen is up (5 s, backing
    /// off to 10 s, as the contract asks) until it returns 200, and
    /// carries on to sign-in once the admin approves. Run it from the screen's `.task`: it stops
    /// when the task is cancelled or the state leaves `.airlockPendingApproval`. Network errors
    /// just mean another wait.
    public func waitForAirlockApproval(initialDelay: Double = 5, maxDelay: Double = 10) async {
        var delaySeconds = initialDelay
        while !Task.isCancelled {
            guard case let .airlockPendingApproval(serverURL) = state else { return }
            try? await Task.sleep(for: .seconds(delaySeconds))
            if Task.isCancelled { return }
            guard case .airlockPendingApproval = state else { return }
            delaySeconds = min(delaySeconds * 1.5, maxDelay)
            guard let admission = try? await client.checkAirlockAdmission() else { continue }
            switch admission {
            case .pendingApproval:
                continue
            case .admitted:
                await refreshAirlockDevice()
                let device = airlockDevice
                await completeAirlockSignIn(code: device?.pendingSignInCode, clientName: device?.label)
                return
            case .deviceRevoked, .notAdmitted:
                // Turned down (revoked while pending), or the server forgot the device.
                await client.forgetAirlockCredential()
                airlockDevice = nil
                state = .airlockPairing(AirlockPairingPrompt(serverURL: serverURL, reason: .approvalDenied))
                return
            }
        }
    }

    /// Leaves the Airlock screens for the server-address screen (wrong address, different server).
    /// A pending device stays paired, keyed to its server, in case the user comes back.
    public func cancelAirlockPairing() {
        lastError = nil
        state = .disconnected
    }

    /// "Forget this server": signs out of Lune while the device is still admitted, removes the
    /// device itself from the server's Airlock (`DELETE /_airlock/device`, so it stops counting
    /// toward the account's device limit; `503` and network failures are retried twice), then
    /// deletes the Airlock token and saved address. The local tokens go either way; if the server
    /// couldn't be told, `lastError` says so on the server-address screen.
    public func forgetServer(retryDelay: Double = 1) async {
        cancelDevicePolling()
        await willEndServerSession?()
        _ = try? await client.logout()
        await client.setCredentials(nil)
        var removedOnServer = airlockDevice == nil
        for attempt in 0..<3 where !removedOnServer {
            do {
                try await client.removeAirlockDeviceFromServer()
                removedOnServer = true
            } catch let error as LuneAPIError {
                let retryable: Bool
                if case .networkError = error { retryable = true } else { retryable = error.httpStatus == 503 }
                guard retryable, attempt < 2 else { break }
                try? await Task.sleep(for: .seconds(retryDelay * Double(attempt + 1)))
            } catch {
                break
            }
        }
        await client.forgetAirlockCredential()
        airlockDevice = nil
        currentUser = nil
        currentSession = nil
        lastError = removedOnServer
            ? nil
            : "Forgotten on this device, but the server couldn't be reached to remove it. The server owner can remove it under Console ▸ Network."
        serverURL = nil
        systemInfo = nil
        state = .disconnected
    }

    /// Starts RFC 8628 device pairing and begins polling in the background.
    public func startDevicePairing(clientName: String = "Lune Apple TV") async throws -> DeviceStartResponse {
        cancelDevicePolling()
        lastError = nil
        let response = try await client.startDevicePairing(clientName: clientName)
        state = .pairing(response, systemInfo)

        pollingTask = Task { [weak self] in
            await self?.runDevicePollLoop(pairing: response)
        }
        return response
    }

    public func cancelDevicePolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    /// Drops the pairing code on screen, for signing in another way. Nobody waits for that code any
    /// more, so coming back to the pairing screen asks for a new one instead of showing it again.
    public func abandonDevicePairing() {
        guard case .pairing = state else { return }
        cancelDevicePolling()
        state = .signedOut(systemInfo)
    }

    /// Signs in with username, password, and optional TOTP/recovery code.
    public func login(
        username: String,
        password: String,
        totpCode: String? = nil,
        clientName: String = "Lune Apple TV"
    ) async throws {
        cancelDevicePolling()
        lastError = nil
        do {
            let tokenResponse = try await client.login(
                username: username,
                password: password,
                totpCode: totpCode,
                clientName: clientName
            )
            applyAuthenticatedUser(tokenResponse.user)
        } catch {
            lastError = error.plainMessage
            throw error
        }
    }

    /// Re-fetches `GET /api/v1/auth/me` (used on bootstrap and "Check Again" after TOTP enrollment).
    public func refreshUser() async throws {
        lastError = nil
        try await hydrateCurrentUser()
    }

    /// Re-fetches `GET /api/v1/system/info` so feature flags like `collections_enabled` stay fresh.
    public func refreshSystemInfo() async {
        guard let info = try? await client.systemInfo() else { return }
        systemInfo = info
    }

    /// Switches the active household profile, rotates stored tokens in Keychain,
    /// and updates `currentUser` / `state`.
    @discardableResult
    public func switchProfile(
        profileID: String,
        pin: String? = nil,
        password: String? = nil,
        clientName: String = "Lune Apple TV"
    ) async throws -> UserDTO {
        cancelDevicePolling()
        lastError = nil
        do {
            let tokenResponse = try await client.switchProfile(
                profileID: profileID,
                pin: pin,
                password: password,
                clientKind: "app",
                clientName: clientName
            )
            // Only now: a wrong PIN must leave the room, the notifications and the profile alone.
            await didSwitchProfile?()
            currentSession = nil
            applyAuthenticatedUser(tokenResponse.user)
            return tokenResponse.user
        } catch {
            lastError = error.plainMessage
            throw error
        }
    }

    /// Updates the current user's preset profile icon (`""` resets to monogram initial) via `PATCH /api/v1/users/me`
    /// and updates `currentUser` / `state` immediately so navigation bar icons refresh live.
    @discardableResult
    public func updateAvatarIcon(_ icon: String) async throws -> UserDTO {
        let profile = try await client.updateMyAvatarIcon(icon)
        let updated = profile.asUserDTO
        applyUpdatedUser(updated)
        return updated
    }

    func applyUpdatedUser(_ user: UserDTO) {
        currentUser = user
        if case .signedIn = state {
            state = .signedIn(user)
        }
    }

    /// Signs out on the server (best-effort) and clears Keychain credentials.
    public func signOut(disconnectServer: Bool = false) async {
        cancelDevicePolling()
        await willEndServerSession?()
        _ = try? await client.logout()
        await client.setCredentials(nil)
        currentUser = nil
        currentSession = nil
        lastError = nil
        if disconnectServer {
            // "Switch Server" keeps the Airlock credential: it is keyed to that server's origin,
            // so coming back doesn't need a new code. `forgetServer()` deletes it.
            serverURL = nil
            systemInfo = nil
            airlockDevice = nil
            state = .disconnected
        } else {
            state = .signedOut(systemInfo)
        }
    }

    // MARK: - Private Helpers

    private func refreshAirlockDevice() async {
        airlockDevice = await client.airlockCredential()
    }

    /// Airlock turned this device away. `removed`: it said `410 device_revoked` (the client has
    /// already deleted the token). Otherwise it was the stealth 404: a stored token the server
    /// doesn't know (e.g. its data was reset — delete it, say so), or never paired here.
    private func requireAirlockPairing(at url: URL, removed: Bool = false) async {
        let hadCredential = await client.airlockCredential() != nil
        if hadCredential {
            await client.forgetAirlockCredential()
        }
        airlockDevice = nil
        lastError = nil
        state = .airlockPairing(AirlockPairingPrompt(serverURL: url, reason: removed || hadCredential ? .deviceRemoved : .required))
    }

    /// After Airlock admits this device: load server info, then sign in with the pairing code.
    /// If the code can't sign in (e.g. an admin code meant only for admission), fall back to
    /// existing session tokens, then to the normal sign-in screen. The Airlock token is kept.
    private func completeAirlockSignIn(code: String?, clientName: String?) async {
        if let info = try? await client.systemInfo() {
            systemInfo = info
            if info.setupRequired {
                state = .needsSetup(info)
                return
            }
        }
        if let code, !code.isEmpty {
            do {
                let token: TokenResponse
                do {
                    token = try await client.redeemAirlockSignIn(code: code, clientName: clientName)
                } catch let LuneAPIError.rateLimited(retryAfter, _) {
                    // Honour Retry-After once (capped), then give up to the normal sign-in.
                    try await Task.sleep(for: .seconds(min(max(retryAfter ?? 2, 1), 30)))
                    token = try await client.redeemAirlockSignIn(code: code, clientName: clientName)
                }
                currentSession = nil
                applyAuthenticatedUser(token.user)
                return
            } catch LuneAPIError.airlockDeviceRevoked {
                let url: URL
                if let serverURL { url = serverURL } else { url = await client.baseURL }
                await requireAirlockPairing(at: url, removed: true)
                return
            } catch LuneAPIError.airlockSignInRefused(.accountDisabled, _) {
                // Signing in another way won't help either: say why and stop there.
                lastError = AirlockSignInRefusal.accountDisabled.message
                state = .signedOut(systemInfo)
                return
            } catch {
                // `pair_ticket_invalid` / `pair_ticket_wrong_device` (or anything else): paired but
                // not signed in, so the normal sign-in screen takes over. No error text, so the
                // tvOS screen starts its own sign-in code straight away.
                lastError = nil
            }
        }
        if await client.currentCredentials() != nil, (try? await hydrateCurrentUser()) != nil {
            lastError = nil
            return
        }
        state = .signedOut(systemInfo)
    }

    private func handleAirlockAdmissionLost(hadCredential: Bool) {
        switch state {
        case .loading, .disconnected, .unreachable, .airlockPairing, .airlockPendingApproval:
            return
        case .needsSetup, .signedOut, .pairing, .totpEnrollmentRequired, .signedIn:
            break
        }
        guard let serverURL else { return }
        cancelDevicePolling()
        let endSession = willEndServerSession
        Task { await endSession?() }
        currentUser = nil
        currentSession = nil
        airlockDevice = nil
        lastError = nil
        state = .airlockPairing(AirlockPairingPrompt(serverURL: serverURL, reason: hadCredential ? .deviceRemoved : .required))
    }

    private func hydrateCurrentUser() async throws {
        let me = try await client.me()
        currentSession = me.session
        applyAuthenticatedUser(me.user)
    }

    private func applyAuthenticatedUser(_ user: UserDTO) {
        currentUser = user
        if user.needsTOTPEnrollment {
            state = .totpEnrollmentRequired(user)
        } else {
            state = .signedIn(user)
        }
    }

    private func runDevicePollLoop(pairing: DeviceStartResponse) async {
        let baseInterval = TimeInterval(max(5, pairing.interval))
        let deadline = Date().addingTimeInterval(TimeInterval(pairing.expiresIn))

        while !Task.isCancelled && Date() < deadline {
            try? await Task.sleep(for: .seconds(baseInterval))
            if Task.isCancelled { return }

            do {
                let tokenResponse = try await client.pollDeviceToken(deviceCode: pairing.deviceCode)
                applyAuthenticatedUser(tokenResponse.user)
                return
            } catch let error as LuneAPIError {
                switch error {
                case .devicePending:
                    continue
                case let .rateLimited(retryAfter, _):
                    if let retryAfter, retryAfter > 0 {
                        try? await Task.sleep(for: .seconds(retryAfter))
                    }
                    continue
                case .deviceExpired, .deviceDenied, .unauthorized:
                    lastError = error.plainMessage
                    state = .signedOut(systemInfo)
                    return
                default:
                    lastError = error.plainMessage
                    continue
                }
            } catch {
                if Task.isCancelled { return }
                lastError = error.plainMessage
                continue
            }
        }

        if !Task.isCancelled {
            lastError = LuneAPIError.deviceExpired.plainMessage
            state = .signedOut(systemInfo)
        }
    }
}
