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
}

public enum LuneAPIError: Error, LocalizedError, Sendable, Hashable {
    case invalidServerURL(String)
    case notLuneServer(String)
    case unauthenticated
    case unauthorized(detail: String)
    case totpRequired(detail: String)
    case pinRequired(detail: String)
    case totpEnrollmentRequired(detail: String)
    case forbidden(detail: String)
    case notFound(detail: String)
    case conflict(detail: String)
    case rateLimited(retryAfter: TimeInterval?, detail: String)
    case devicePending
    case deviceExpired
    case deviceDenied
    case httpError(status: Int, title: String?, detail: String, retryAfter: TimeInterval?, totpRequired: Bool)
    case invalidResponse
    case decodingError(String)
    case networkError(String)

    public var httpStatus: Int? {
        switch self {
        case .unauthorized, .totpRequired, .pinRequired:
            return 401
        case .totpEnrollmentRequired, .forbidden, .deviceDenied:
            return 403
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
        if case .pinRequired = self {
            return true
        }
        return false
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
