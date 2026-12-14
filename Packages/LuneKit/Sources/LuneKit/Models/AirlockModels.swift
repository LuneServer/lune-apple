import Foundation

// Lune Airlock ("lune-airlock"): the admission layer in front of a Lune server's public address.
// A device without an Airlock token sees a plain `404 page not found` on every path, so a 404 from
// a remote address this app holds no token for means "needs pairing", not "server down".

public enum AirlockHeader {
    /// Sent on every request to an Airlock origin (API, SSE, artwork, subtitles, refresh,
    /// `/_airlock/device`), never on `/_airlock/pair` or `/_airlock/s/...` stream passes, and
    /// never cross-origin.
    public static let token = "X-Lune-Airlock-Token"
    /// Stable code on Airlock's own replies: `pending_approval` (403), `device_revoked` (410).
    public static let error = "X-Lune-Airlock-Error"
    /// Stable code on refused one-code sign-ins (`/api/v1/auth/pair/redeem`).
    public static let pairError = "X-Lune-Pair-Error"
}

/// Why `POST /api/v1/auth/pair/redeem` refused, from `X-Lune-Pair-Error` (never the `detail` text,
/// which is for people and may change). Never a 401, so it can't be mistaken for an expired session.
public enum AirlockSignInRefusal: Sendable, Hashable {
    /// `400 pair_ticket_invalid`: unknown, expired or already used.
    case ticketInvalid
    /// `403 pair_ticket_wrong_device`: another device paired with this code.
    case wrongDevice
    /// `403 account_disabled`.
    case accountDisabled
    /// A code this client doesn't know yet.
    case other(code: String, status: Int)

    public init(code: String, status: Int) {
        switch code {
        case "pair_ticket_invalid": self = .ticketInvalid
        case "pair_ticket_wrong_device": self = .wrongDevice
        case "account_disabled": self = .accountDisabled
        default: self = .other(code: code, status: status)
        }
    }

    public var httpStatus: Int {
        switch self {
        case .ticketInvalid: return 400
        case .wrongDevice, .accountDisabled: return 403
        case let .other(_, status): return status
        }
    }

    /// Text for the sign-in screen, when it needs any.
    public var message: String? {
        switch self {
        case .accountDisabled:
            return "This Lune account has been disabled. Ask the server owner."
        case .ticketInvalid, .wrongDevice, .other:
            return nil
        }
    }
}

/// Pairing-code rules shared with the server (`internal/airlock/crypto.go`).
public enum AirlockPairingCode {
    /// Characters the server generates codes from (no `I`, `L`, `O`, `0`, `1`).
    public static let alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
    /// Length of a generated code once normalised (`ABCD-EFGH` → 8).
    public static let length = 8

    /// Mirrors `NormalizePairingCode`: upper-cases, then keeps only ASCII `A`–`Z` and `0`–`9`, so
    /// case, spaces and dashes don't matter.
    public static func normalize(_ raw: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().unicodeScalars {
            switch scalar.value {
            case 0x41...0x5A, 0x30...0x39:
                out.append(scalar)
            default:
                continue
            }
        }
        return String(out)
    }

    /// `ABCDEFGH` → `ABCD-EFGH` for display; other lengths are returned as normalised.
    public static func formatted(_ raw: String) -> String {
        let code = normalize(raw)
        guard code.count == length else { return code }
        return "\(code.prefix(length / 2))-\(code.suffix(length / 2))"
    }

    /// True when `raw` normalises to a full-length code. The server's redeem endpoint accepts 4–32
    /// characters, but every code it generates is 8.
    public static func isComplete(_ raw: String) -> Bool {
        normalize(raw).count == length
    }
}

/// `POST {base}/_airlock/pair` body (JSON, so Airlock admits the device as an app, not a browser).
public struct AirlockPairRequest: Codable, Sendable, Hashable {
    public let code: String
    public let deviceName: String

    public init(code: String, deviceName: String) {
        self.code = code
        self.deviceName = deviceName
    }

    enum CodingKeys: String, CodingKey {
        case code
        case deviceName = "device_name"
    }
}

/// `201` reply from `POST /_airlock/pair`.
public struct AirlockPairResponse: Codable, Sendable, Hashable {
    public let deviceID: String
    public let deviceToken: String
    public let label: String
    /// The server requires an admin to approve new devices; until then every request with the
    /// token answers `403 {"error":"pending_approval"}`.
    public let pending: Bool
    public let message: String?

    public init(deviceID: String, deviceToken: String, label: String, pending: Bool, message: String? = nil) {
        self.deviceID = deviceID
        self.deviceToken = deviceToken
        self.label = label
        self.pending = pending
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case deviceToken = "device_token"
        case label, pending, message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        deviceToken = try c.decode(String.self, forKey: .deviceToken)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        pending = try c.decodeIfPresent(Bool.self, forKey: .pending) ?? false
        message = try c.decodeIfPresent(String.self, forKey: .message)
    }
}

/// `POST /api/v1/auth/pair/redeem` body: the pairing code doubles as a one-time sign-in ticket.
public struct AirlockRedeemRequest: Codable, Sendable, Hashable {
    public let code: String
    public let clientKind: String
    public let clientName: String?

    public init(code: String, clientKind: String = "app", clientName: String? = nil) {
        self.code = code
        self.clientKind = clientKind
        self.clientName = clientName
    }

    enum CodingKeys: String, CodingKey {
        case code
        case clientKind = "client_kind"
        case clientName = "client_name"
    }
}

/// `POST /api/v1/airlock/pair` reply: a short-lived code a signed-in user hands to a new device.
public struct AirlockPairWindow: Codable, Sendable, Hashable {
    public let code: String
    public let pairPath: String
    public let expiresAt: Date

    public init(code: String, pairPath: String, expiresAt: Date) {
        self.code = code
        self.pairPath = pairPath
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case code
        case pairPath = "pair_path"
        case expiresAt = "expires_at"
    }
}

/// `POST /api/v1/airlock/pair` body.
public struct AirlockOpenPairRequest: Codable, Sendable, Hashable {
    public let label: String?

    public init(label: String? = nil) {
        self.label = label
    }
}

/// `GET /api/v1/airlock/status`.
public struct AirlockStatus: Codable, Sendable, Hashable {
    public let enabled: Bool
    public let active: Bool
    public let requireAdminApproval: Bool
    public let maxDevicesPerUser: Int

    public init(enabled: Bool, active: Bool, requireAdminApproval: Bool = false, maxDevicesPerUser: Int = 0) {
        self.enabled = enabled
        self.active = active
        self.requireAdminApproval = requireAdminApproval
        self.maxDevicesPerUser = maxDevicesPerUser
    }

    enum CodingKeys: String, CodingKey {
        case enabled, active
        case requireAdminApproval = "require_admin_approval"
        case maxDevicesPerUser = "max_devices_per_user"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        requireAdminApproval = try c.decodeIfPresent(Bool.self, forKey: .requireAdminApproval) ?? false
        maxDevicesPerUser = try c.decodeIfPresent(Int.self, forKey: .maxDevicesPerUser) ?? 0
    }
}

/// This device's admission to one Airlock origin. A device credential, separate from the user
/// session: signing out keeps it, forgetting the server deletes it.
public struct AirlockCredential: Codable, Sendable, Hashable {
    /// Origin (`scheme://host[:port]`) the token was issued for; the header is only sent there.
    public var serverURL: URL
    public var deviceID: String
    public var deviceToken: String
    public var label: String
    /// Waiting for the server admin's approval.
    public var pending: Bool
    /// The pairing code, kept only until the one-code sign-in (`/auth/pair/redeem`) has been tried,
    /// so a TV that was waiting for approval can still sign itself in after a relaunch.
    public var pendingSignInCode: String?
    public var pairedAt: Date

    public init(
        serverURL: URL,
        deviceID: String,
        deviceToken: String,
        label: String,
        pending: Bool,
        pendingSignInCode: String? = nil,
        pairedAt: Date = Date()
    ) {
        self.serverURL = AirlockCredential.origin(of: serverURL)
        self.deviceID = deviceID
        self.deviceToken = deviceToken
        self.label = label
        self.pending = pending
        self.pendingSignInCode = pendingSignInCode
        self.pairedAt = pairedAt
    }

    /// `https://Lune.Example.com:443/sub/` → `https://lune.example.com`. Default ports are dropped
    /// so `:443` and no port key the same credential.
    public static func origin(of url: URL) -> URL {
        let scheme = url.scheme?.lowercased() ?? "https"
        let host = url.host?.lowercased() ?? ""
        var raw = "\(scheme)://\(host.contains(":") ? "[\(host)]" : host)"
        if let port = url.port, !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) {
            raw += ":\(port)"
        }
        return URL(string: raw) ?? url
    }
}

/// Where this device stands with a server's Airlock, as seen from a probe of `/api/v1/system/info`.
public enum AirlockAdmission: Sendable, Equatable {
    /// Requests reach Lune (no Airlock, LAN, or an admitted token).
    case admitted
    /// Paired but waiting for the server admin.
    case pendingApproval
    /// `410 device_revoked`: this device was removed (or, while pending, turned down). The
    /// credential has already been deleted.
    case deviceRevoked
    /// A plain 404: no Airlock token, or one the server doesn't know (e.g. its data was reset).
    case notAdmitted
}

/// Failures of `POST /_airlock/pair`, worded for a TV screen.
public enum AirlockPairError: Error, LocalizedError, Sendable, Equatable {
    /// 404: wrong, expired or already-used code, or this network is locked out for a while after
    /// 10 wrong codes (Airlock deliberately never says which).
    case codeRejected
    /// 403 `maximum admitted devices reached`.
    case deviceLimitReached
    /// 503: Airlock could not save the new device.
    case serverUnavailable

    public var errorDescription: String? {
        switch self {
        case .codeRejected:
            return "That code didn't work. Check the code. If you've tried several times, wait 10 minutes."
        case .deviceLimitReached:
            return "This account already has the most devices the server allows. Remove an old device in Lune on your phone or computer, then try this code again — it still works until it expires."
        case .serverUnavailable:
            return "The server couldn't finish pairing right now. Try again in a moment."
        }
    }
}
