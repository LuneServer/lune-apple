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
    public let collectionsEnabled: Bool
    /// Watch Together is available (`watch_together_enabled`). Absent on servers that predate it,
    /// which have no `/api/v1/together` routes, so it decodes as `false` there.
    public let watchTogetherEnabled: Bool
    public let availableRatingSources: [RatingSource]
    public let authMethods: [String]
    /// The server can describe a pairing code's device before approval
    /// (`device_approval_lookup`, `POST /api/v1/auth/device/lookup` and `/deny`). Older servers
    /// lack it; there the apps approve the code directly as before.
    public let deviceApprovalLookup: Bool

    public init(
        brand: String,
        tagline: String,
        version: String,
        edgeMode: String,
        publicURL: String? = nil,
        setupRequired: Bool,
        requestsEnabled: Bool,
        collectionsEnabled: Bool = false,
        watchTogetherEnabled: Bool = false,
        availableRatingSources: [RatingSource] = RatingSource.defaultAvailableSources,
        authMethods: [String],
        deviceApprovalLookup: Bool = false
    ) {
        self.brand = brand
        self.tagline = tagline
        self.version = version
        self.edgeMode = edgeMode
        self.publicURL = publicURL
        self.setupRequired = setupRequired
        self.requestsEnabled = requestsEnabled
        self.collectionsEnabled = collectionsEnabled
        self.watchTogetherEnabled = watchTogetherEnabled
        self.availableRatingSources = availableRatingSources
        self.authMethods = authMethods
        self.deviceApprovalLookup = deviceApprovalLookup
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.brand = try container.decode(String.self, forKey: .brand)
        self.tagline = try container.decode(String.self, forKey: .tagline)
        self.version = try container.decode(String.self, forKey: .version)
        self.edgeMode = try container.decode(String.self, forKey: .edgeMode)
        self.publicURL = try container.decodeIfPresent(String.self, forKey: .publicURL)
        self.setupRequired = try container.decode(Bool.self, forKey: .setupRequired)
        self.requestsEnabled = try container.decodeIfPresent(Bool.self, forKey: .requestsEnabled) ?? false
        self.collectionsEnabled = try container.decodeIfPresent(Bool.self, forKey: .collectionsEnabled) ?? false
        self.watchTogetherEnabled = try container.decodeIfPresent(Bool.self, forKey: .watchTogetherEnabled) ?? false
        if let rawSources = try container.decodeIfPresent([String].self, forKey: .availableRatingSources) {
            self.availableRatingSources = rawSources.compactMap { RatingSource(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }
        } else {
            self.availableRatingSources = RatingSource.defaultAvailableSources
        }
        self.authMethods = try container.decodeIfPresent([String].self, forKey: .authMethods) ?? []
        self.deviceApprovalLookup = try container.decodeIfPresent(Bool.self, forKey: .deviceApprovalLookup) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case brand
        case tagline
        case version
        case edgeMode = "edge_mode"
        case publicURL = "public_url"
        case setupRequired = "setup_required"
        case requestsEnabled = "requests_enabled"
        case collectionsEnabled = "collections_enabled"
        case watchTogetherEnabled = "watch_together_enabled"
        case availableRatingSources = "available_rating_sources"
        case authMethods = "auth_methods"
        case deviceApprovalLookup = "device_approval_lookup"
    }

    /// Returns the canonical pairing origin URL (`publicURL` if non-empty, otherwise fallback server URL).
    public func canonicalPairingOrigin(fallback serverURL: URL) -> URL {
        if let publicURL, !publicURL.isEmpty, let parsed = URL(string: publicURL) {
            return parsed
        }
        return serverURL
    }
}

public typealias SystemInfoDTO = SystemInfo
