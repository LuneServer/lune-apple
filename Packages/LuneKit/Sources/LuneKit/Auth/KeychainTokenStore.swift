import Foundation
import Security

public struct StoredCredentials: Codable, Sendable, Hashable {
    public var serverURL: URL
    public var sessionID: String
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(
        serverURL: URL,
        sessionID: String,
        accessToken: String,
        refreshToken: String,
        expiresAt: Date
    ) {
        self.serverURL = serverURL
        self.sessionID = sessionID
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

public protocol TokenStore: Sendable {
    func load() async -> StoredCredentials?
    func save(_ credentials: StoredCredentials) async throws
    func clear() async throws
    func loadServerURL() async -> URL?
    func saveServerURL(_ url: URL) async throws
    /// The Airlock device credential for `serverURL`'s origin, if this device was paired there.
    func loadAirlockCredential(for serverURL: URL) async -> AirlockCredential?
    /// Saves an Airlock credential under its own origin. Kept apart from session credentials:
    /// `clear()` (sign-out) never touches it.
    func saveAirlockCredential(_ credential: AirlockCredential) async throws
    func clearAirlockCredential(for serverURL: URL) async throws
}

/// Keychain-backed store for server URL and rotating Bearer/Refresh tokens.
public actor KeychainTokenStore: TokenStore {
    private let service: String
    private let credentialsAccount: String
    private let serverURLAccount: String

    public init(
        service: String = "com.luneserver.lune.credentials",
        credentialsAccount: String = "session_credentials",
        serverURLAccount: String = "server_url"
    ) {
        self.service = service
        self.credentialsAccount = credentialsAccount
        self.serverURLAccount = serverURLAccount
    }

    public func load() -> StoredCredentials? {
        guard let data = readItem(account: credentialsAccount) else { return nil }
        return try? LuneDateCoding.makeDecoder().decode(StoredCredentials.self, from: data)
    }

    public func save(_ credentials: StoredCredentials) throws {
        let data = try LuneDateCoding.makeEncoder().encode(credentials)
        try writeItem(data, account: credentialsAccount)
        try saveServerURL(credentials.serverURL)
    }

    public func clear() throws {
        try deleteItem(account: credentialsAccount)
    }

    public func loadServerURL() -> URL? {
        if let creds = load() {
            return creds.serverURL
        }
        guard let data = readItem(account: serverURLAccount),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        return URL(string: raw)
    }

    public func saveServerURL(_ url: URL) throws {
        guard let data = url.absoluteString.data(using: .utf8) else { return }
        try writeItem(data, account: serverURLAccount)
    }

    public func loadAirlockCredential(for serverURL: URL) -> AirlockCredential? {
        guard let data = readItem(account: Self.airlockAccount(for: serverURL)) else { return nil }
        return try? LuneDateCoding.makeDecoder().decode(AirlockCredential.self, from: data)
    }

    public func saveAirlockCredential(_ credential: AirlockCredential) throws {
        let data = try LuneDateCoding.makeEncoder().encode(credential)
        try writeItem(data, account: Self.airlockAccount(for: credential.serverURL))
    }

    public func clearAirlockCredential(for serverURL: URL) throws {
        try deleteItem(account: Self.airlockAccount(for: serverURL))
    }

    /// One Keychain item per server origin (`airlock_device:https://lune.example.com`).
    static func airlockAccount(for serverURL: URL) -> String {
        "airlock_device:" + AirlockCredential.origin(of: serverURL).absoluteString
    }

    private func readItem(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func writeItem(_ data: Data, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.osStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeychainError.osStatus(updateStatus)
        }
    }

    private func deleteItem(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.osStatus(status)
        }
    }
}

public enum KeychainError: Error, LocalizedError, Sendable {
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case let .osStatus(code):
            return "Keychain operation failed with status \(code)."
        }
    }
}

/// In-memory `TokenStore` for unit tests and SwiftUI previews.
public actor InMemoryTokenStore: TokenStore {
    private var credentials: StoredCredentials?
    private var serverURL: URL?
    private var airlock: [URL: AirlockCredential] = [:]

    public init(credentials: StoredCredentials? = nil, serverURL: URL? = nil) {
        self.credentials = credentials
        self.serverURL = serverURL ?? credentials?.serverURL
    }

    public func load() -> StoredCredentials? {
        credentials
    }

    public func save(_ credentials: StoredCredentials) {
        self.credentials = credentials
        self.serverURL = credentials.serverURL
    }

    public func clear() {
        self.credentials = nil
    }

    public func loadServerURL() -> URL? {
        credentials?.serverURL ?? serverURL
    }

    public func saveServerURL(_ url: URL) {
        self.serverURL = url
    }

    public func loadAirlockCredential(for serverURL: URL) -> AirlockCredential? {
        airlock[AirlockCredential.origin(of: serverURL)]
    }

    public func saveAirlockCredential(_ credential: AirlockCredential) {
        airlock[credential.serverURL] = credential
    }

    public func clearAirlockCredential(for serverURL: URL) {
        airlock[AirlockCredential.origin(of: serverURL)] = nil
    }
}
