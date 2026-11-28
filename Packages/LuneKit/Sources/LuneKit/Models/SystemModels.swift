import Foundation

public struct HealthStatus: Codable, Sendable, Hashable {
    public let status: String
    public let version: String
    public let edgeMode: String
    public let databaseOK: Bool
    public let uptimeSeconds: Int64

    public init(
        status: String,
        version: String,
        edgeMode: String,
        databaseOK: Bool,
        uptimeSeconds: Int64
    ) {
        self.status = status
        self.version = version
        self.edgeMode = edgeMode
        self.databaseOK = databaseOK
        self.uptimeSeconds = uptimeSeconds
    }

    enum CodingKeys: String, CodingKey {
        case status
        case version
        case edgeMode = "edge_mode"
        case databaseOK = "database_ok"
        case uptimeSeconds = "uptime_seconds"
    }
}

public struct SystemInfo: Codable, Sendable, Hashable {
    public let brand: String
    public let tagline: String
    public let version: String
    public let edgeMode: String
    public let publicURL: String?
    public let setupRequired: Bool
    public let requestsEnabled: Bool
    public let authMethods: [String]

    public init(
        brand: String,
        tagline: String,
        version: String,
        edgeMode: String,
        publicURL: String? = nil,
        setupRequired: Bool,
        requestsEnabled: Bool,
        authMethods: [String]
    ) {
        self.brand = brand
        self.tagline = tagline
        self.version = version
        self.edgeMode = edgeMode
        self.publicURL = publicURL
        self.setupRequired = setupRequired
        self.requestsEnabled = requestsEnabled
        self.authMethods = authMethods
    }

    enum CodingKeys: String, CodingKey {
        case brand
        case tagline
        case version
        case edgeMode = "edge_mode"
        case publicURL = "public_url"
        case setupRequired = "setup_required"
        case requestsEnabled = "requests_enabled"
        case authMethods = "auth_methods"
    }

    /// Returns the canonical pairing origin URL (`publicURL` if non-empty, otherwise fallback server URL).
    public func canonicalPairingOrigin(fallback serverURL: URL) -> URL {
        if let publicURL, !publicURL.isEmpty, let parsed = URL(string: publicURL) {
            return parsed
        }
        return serverURL
    }
}
