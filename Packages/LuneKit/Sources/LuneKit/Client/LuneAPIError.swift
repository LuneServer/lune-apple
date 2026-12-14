import Foundation

public struct ProblemDetailError: Codable, Sendable, Hashable {
    public let location: String?
    public let message: String?
}

public struct ProblemDetailsEnvelope: Codable, Sendable, Hashable {
    public let status: Int?
    public let title: String?
    public let detail: String?
    public let errors: [ProblemDetailError]?
    /// Airlock gate replies use `{"error": "...", "detail": "..."}` instead of Problem Details.
    public let error: String?
}

/// `X-Lune-Profile-Auth-Error` values: why a profile switch or PIN change was refused. These
/// 401s are about a PIN or the household owner's approval, never an expired session.
public enum ProfileAuthChallenge: String, Sendable, Hashable {
    case pinRequired = "pin_required"
    case invalidPIN = "invalid_pin"
    case ownerPINRequired = "owner_pin_required"
    case ownerPasswordRequired = "owner_password_required"
    case invalidOwnerPassword = "invalid_owner_password"
    case currentPINRequired = "current_pin_required"
    case invalidCurrentPassword = "invalid_current_password"

    /// The prompt a switch needs next, when this challenge asks for one.
    public var switchRequirement: ProfileSwitchRequirement? {
        switch self {
        case .pinRequired: return .pin
        case .ownerPINRequired: return .ownerPIN
        case .ownerPasswordRequired: return .ownerPassword
        default: return nil
        }
    }
}

public enum LuneAPIError: Error, LocalizedError, Sendable, Hashable {
    case invalidServerURL(String)
    case notLuneServer(String)
    case unauthenticated
    case unauthorized(detail: String)
    case totpRequired(detail: String)
    case pinRequired(detail: String)
    /// A profile PIN / owner-approval challenge, from `X-Lune-Profile-Auth-Error`.
    case profileAuth(ProfileAuthChallenge, detail: String)
    case totpEnrollmentRequired(detail: String)
    case forbidden(detail: String)
    case notFound(detail: String)
    case conflict(detail: String)
    case rateLimited(retryAfter: TimeInterval?, detail: String)
    case devicePending
    case deviceExpired
    case deviceDenied
    /// Airlock: this device is paired but the server admin has not approved it yet
    /// (`403` + `X-Lune-Gate-Error: pending_approval`).
    case airlockPendingApproval
    /// Airlock: this device was removed from the server (admin revoke, user disabled or deleted,
    /// self-forget, or 400 idle days): `410` + `X-Lune-Gate-Error: device_revoked`. Definitive:
    /// the gate token is deleted and the device must pair again. Never an expired session.
    case airlockDeviceRevoked
    /// One-code sign-in (`POST /api/v1/auth/pair/redeem`) refused, keyed on `X-Lune-Pair-Error`.
    case airlockSignInRefused(AirlockSignInRefusal, detail: String)
    case httpError(status: Int, title: String?, detail: String, retryAfter: TimeInterval?, totpRequired: Bool)
    case invalidResponse
    case decodingError(String)
    case networkError(String)

    public var httpStatus: Int? {
        switch self {
        case .unauthorized, .totpRequired, .pinRequired, .profileAuth:
            return 401
        case .totpEnrollmentRequired, .forbidden, .deviceDenied, .airlockPendingApproval:
            return 403
        case .airlockDeviceRevoked:
            return 410
        case let .airlockSignInRefused(refusal, _):
            return refusal.httpStatus
        case .notFound:
            return 404
        case .conflict:
            return 409
        case .deviceExpired:
            return 410
        case .devicePending:
            return 428
        case .rateLimited:
            return 429
        case let .httpError(status, _, _, _, _):
            return status
        default:
            return nil
        }
    }

    public var retryAfter: TimeInterval? {
        switch self {
        case let .rateLimited(retryAfter, _):
            return retryAfter
        case let .httpError(_, _, _, retryAfter, _):
            return retryAfter
        default:
            return nil
        }
    }

    public var isTOTPRequired: Bool {
        switch self {
        case .totpRequired:
            return true
        case let .httpError(_, _, _, _, totpRequired):
            return totpRequired
        default:
            return false
        }
    }

    public var isPINRequired: Bool {
        switch self {
        case .pinRequired:
            return true
        case let .profileAuth(challenge, _):
            return challenge == .pinRequired || challenge == .ownerPINRequired
        default:
            return false
        }
    }

    /// The profile PIN / owner-approval challenge, if this is one.
    public var profileAuthChallenge: ProfileAuthChallenge? {
        if case let .profileAuth(challenge, _) = self {
            return challenge
        }
        return nil
    }

    public var errorDescription: String? {
        switch self {
        case let .invalidServerURL(raw):
            return "Invalid server URL: \(raw)"
        case let .notLuneServer(found):
            return "Server at this address is not a Lune server (\(found))."
        case .unauthenticated:
            return "Not signed in."
        case let .unauthorized(detail):
            return detail
        case let .totpRequired(detail):
            return detail
        case let .pinRequired(detail):
            return detail
        case let .profileAuth(_, detail):
            return detail
        case let .totpEnrollmentRequired(detail):
            return detail
        case let .forbidden(detail):
            return detail
        case let .notFound(detail):
            return detail
        case let .conflict(detail):
            return detail
        case let .rateLimited(retryAfter, detail):
            if let retryAfter, retryAfter > 0 {
                return "\(detail) (retry after \(Int(ceil(retryAfter)))s)"
            }
            return detail
        case .devicePending:
            return "Authorization pending."
        case .deviceExpired:
            return "Pairing code expired. Generate a new code to try again."
        case .deviceDenied:
            return "Pairing request was denied."
        case .airlockPendingApproval:
            return "Waiting for the server owner to approve this device."
        case .airlockDeviceRevoked:
            return "This device was removed from the server. Pair it again with a new code."
        case let .airlockSignInRefused(refusal, detail):
            return refusal.message ?? detail
        case let .httpError(status, title, detail, _, _):
            if !detail.isEmpty { return detail }
            if let title, !title.isEmpty { return title }
            return "Server returned HTTP \(status)."
        case .invalidResponse:
            return "Invalid server response."
        case let .decodingError(msg):
            return "Failed to decode server response: \(msg)"
        case let .networkError(msg):
            return msg
        }
    }

    /// Reads `X-Lune-Profile-Auth-Error`, falling back to `X-Lune-PIN-Required` from older servers.
    /// Non-nil means a 401 is a PIN/owner-approval challenge, not an expired session.
    public static func profileAuthChallenge(in response: HTTPURLResponse) -> ProfileAuthChallenge? {
        let raw = response.value(forHTTPHeaderField: "X-Lune-Profile-Auth-Error")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if let raw, !raw.isEmpty {
            // An unknown value from a newer server is still a profile challenge.
            return ProfileAuthChallenge(rawValue: raw) ?? .invalidPIN
        }
        return nil
    }

    /// Parses an HTTP error response from Lune (RFC 9457 Problem Details or raw `{status, detail}`).
    public static func from(
        response: HTTPURLResponse,
        data: Data,
        isDeviceTokenPoll: Bool = false
    ) -> LuneAPIError {
        let status = response.statusCode
        let retryAfter = parseRetryAfter(response.value(forHTTPHeaderField: "Retry-After"))
        let totpHeader = response.value(forHTTPHeaderField: "X-Lune-TOTP-Required")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "true"
        let pinHeader = response.value(forHTTPHeaderField: "X-Lune-PIN-Required")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "true"
        let profileAuth = profileAuthChallenge(in: response)

        let envelope = try? JSONDecoder().decode(ProblemDetailsEnvelope.self, from: data)
        let rawDetail: String
        if let d = envelope?.detail, !d.isEmpty {
            rawDetail = d
        } else if let t = envelope?.title, !t.isEmpty {
            rawDetail = t
        } else if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.count < 300 {
            rawDetail = text
        } else {
            rawDetail = HTTPURLResponse.localizedString(forStatusCode: status)
        }

        // Airlock codes come first: the gate's 410 must not read as an expired device-flow code,
        // and Lune's own stream 410 ("stream access is no longer allowed") has no gate header.
        switch airlockGateError(in: response, data: data) {
        case "device_revoked" where status == 410:
            return .airlockDeviceRevoked
        case "pending_approval" where status == 403:
            return .airlockPendingApproval
        default:
            break
        }
        if let code = response.value(forHTTPHeaderField: AirlockHeader.pairError)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
            return .airlockSignInRefused(AirlockSignInRefusal(code: code, status: status), detail: rawDetail)
        }

        if isDeviceTokenPoll {
            switch status {
            case 428:
                return .devicePending
            case 410:
                return .deviceExpired
            case 403:
                if rawDetail.localizedCaseInsensitiveContains("access_denied") {
                    return .deviceDenied
                }
            default:
                break
            }
        }

        switch status {
        case 401:
            if totpHeader {
                return .totpRequired(detail: rawDetail)
            }
            if let profileAuth {
                return .profileAuth(profileAuth, detail: rawDetail)
            }
            if pinHeader {
                return .pinRequired(detail: rawDetail)
            }
            return .unauthorized(detail: rawDetail)
        case 403:
            if rawDetail.localizedCaseInsensitiveContains("two-factor authentication setup is required") {
                return .totpEnrollmentRequired(detail: rawDetail)
            }
            return .forbidden(detail: rawDetail)
        case 404:
            return .notFound(detail: rawDetail)
        case 409:
            return .conflict(detail: rawDetail)
        case 428:
            return .devicePending
        case 410:
            return .deviceExpired
        case 429:
            return .rateLimited(retryAfter: retryAfter, detail: rawDetail)
        default:
            return .httpError(
                status: status,
                title: envelope?.title,
                detail: rawDetail,
                retryAfter: retryAfter,
                totpRequired: totpHeader
            )
        }
    }

    /// A 404 whose body was exactly the gate's `404 page not found` (see `isPlainNotFound`), as
    /// opposed to Lune's JSON 404s or another site's HTML error page.
    public var isPlainNotFound: Bool {
        if case let .notFound(detail) = self {
            return detail == "404 page not found"
        }
        return false
    }

    /// The gate's stable code: `X-Lune-Gate-Error`, else the body's `error` field.
    public static func airlockGateError(in response: HTTPURLResponse, data: Data?) -> String? {
        if let header = response.value(forHTTPHeaderField: AirlockHeader.gateError)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !header.isEmpty {
            return header
        }
        guard let data, !data.isEmpty else { return nil }
        return (try? JSONDecoder().decode(ProblemDetailsEnvelope.self, from: data))?.error
    }

    /// The gate's `410` + `X-Lune-Gate-Error: device_revoked`. Only a holder of a once-valid app
    /// token ever sees it; unknown tokens still get the stealth 404. A bare 410 (Lune's stream
    /// authoriser uses one) doesn't count.
    public static func isAirlockDeviceRevoked(_ response: HTTPURLResponse, data: Data?) -> Bool {
        response.statusCode == 410 && airlockGateError(in: response, data: data) == "device_revoked"
    }

    /// The body Go's `http.Error` writes for a bare 404, which is all Airlock ever says to a device
    /// it doesn't admit. Lune's own API 404s are JSON Problem Details, so this text on an API path
    /// means the gate (or a non-Lune server) answered.
    public static func isPlainNotFound(status: Int, data: Data) -> Bool {
        guard status == 404 else { return false }
        let text = String(data: data.prefix(64), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "404 page not found"
    }

    private static func parseRetryAfter(_ header: String?) -> TimeInterval? {
        guard let header = header?.trimmingCharacters(in: .whitespacesAndNewlines), !header.isEmpty else {
            return nil
        }
        if let seconds = TimeInterval(header), seconds >= 0 {
            return seconds
        }
        return nil
    }
}
