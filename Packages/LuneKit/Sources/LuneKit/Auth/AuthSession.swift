import Foundation
import Observation

@Observable
@MainActor
public final class AuthSession {
    public enum State: Sendable, Equatable {
        case loading
        case disconnected
        case needsSetup(SystemInfo)
        case signedOut(SystemInfo?)
        case pairing(DeviceStartResponse, SystemInfo?)
        case totpEnrollmentRequired(UserDTO)
        case signedIn(UserDTO)
    }

    public private(set) var state: State = .loading
    public private(set) var serverURL: URL?
    public private(set) var systemInfo: SystemInfo?
    public private(set) var currentUser: UserDTO?
    public private(set) var currentSession: SessionDTO?
    public private(set) var lastError: String?

    public let client: LuneClient
    /// Runs before this session's server-side session is replaced or ended (profile switch, sign
    /// out), while its tokens are still valid, e.g. to leave a Watch Together room. Server-side
    /// state keyed by the session can't be cleaned up once the tokens have rotated.
    public var willEndServerSession: (@MainActor () async -> Void)?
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

        let storedCreds = await client.loadStoredCredentials()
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

        do {
            let info = try await client.systemInfo()
            systemInfo = info
            if info.setupRequired {
                state = .needsSetup(info)
                return
            }
            if storedCreds != nil {
                try await hydrateCurrentUser()
            } else {
                state = .signedOut(info)
            }
        } catch let error as LuneAPIError {
            lastError = error.localizedDescription
            if error.httpStatus == 401 {
                await client.setCredentials(nil)
                state = .signedOut(systemInfo)
            } else {
                state = storedCreds != nil ? .signedOut(systemInfo) : .disconnected
            }
        } catch {
            lastError = error.localizedDescription
            state = .disconnected
        }
    }

    /// Validates a user-entered server URL (`/healthz` + `/api/v1/system/info`) and transitions state.
    public func connect(to rawURL: String) async throws -> SystemInfo {
        lastError = nil
        let parsed = try LuneClient.parseServerURL(rawURL)
        await client.setBaseURL(parsed)
        do {
            _ = try? await client.health()
            let info = try await client.systemInfo()
            try? await tokenStore.saveServerURL(parsed)
            self.serverURL = parsed
            self.systemInfo = info
            if info.setupRequired {
                self.state = .needsSetup(info)
            } else {
                self.state = .signedOut(info)
            }
            return info
        } catch {
            self.lastError = error.localizedDescription
            throw error
        }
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
            lastError = error.localizedDescription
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
        await willEndServerSession?()
        do {
            let tokenResponse = try await client.switchProfile(
                profileID: profileID,
                pin: pin,
                password: password,
                clientKind: "app",
                clientName: clientName
            )
            currentSession = nil
            applyAuthenticatedUser(tokenResponse.user)
            return tokenResponse.user
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Updates user display name or playback/UI preferences via `PATCH /api/v1/users/me`.
    @discardableResult
    public func updatePreferences(_ preferences: UserPreferences) async throws -> UserDTO {
        let profile = try await client.updateProfile(preferences: preferences)
        let updated = profile.asUserDTO
        currentUser = updated
        if case .signedIn = state {
            state = .signedIn(updated)
        }
        return updated
    }

    /// Updates the current user's preset profile icon (`""` resets to monogram initial) via `PATCH /api/v1/users/me`
    /// and updates `currentUser` / `state` immediately so navigation bar icons refresh live.
    @discardableResult
    public func updateAvatarIcon(_ icon: String) async throws -> UserDTO {
        let profile = try await client.updateMyAvatarIcon(icon)
        let updated = profile.asUserDTO
        currentUser = updated
        if case .signedIn = state {
            state = .signedIn(updated)
        }
        return updated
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
            serverURL = nil
            systemInfo = nil
            state = .disconnected
        } else {
            state = .signedOut(systemInfo)
        }
    }

    // MARK: - Private Helpers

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
                    lastError = error.localizedDescription
                    state = .signedOut(systemInfo)
                    return
                default:
                    lastError = error.localizedDescription
                    continue
                }
            } catch {
                if Task.isCancelled { return }
                lastError = error.localizedDescription
                continue
            }
        }

        if !Task.isCancelled {
            lastError = LuneAPIError.deviceExpired.localizedDescription
            state = .signedOut(systemInfo)
        }
    }
}
