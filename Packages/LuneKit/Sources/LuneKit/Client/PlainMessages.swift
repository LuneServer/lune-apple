import Foundation

public extension Error {
    /// The request was called off (the screen closed, a newer one replaced it). Never an error to
    /// show anyone.
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }

    /// One plain sentence to show for this error, or nil when it was only cancelled.
    var plainMessage: String? {
        if isCancellation { return nil }
        if let urlError = self as? URLError { return PlainMessages.sentence(for: urlError) }
        if let described = (self as? LocalizedError)?.errorDescription, !described.isEmpty { return described }
        return PlainMessages.somethingWrong
    }
}

/// Turns the server's own messages, which are often lower case or written for developers, into plain
/// sentences that say what to do next. Same words as lune-web's `lib/errorMessage.ts`.
public enum PlainMessages {
    public static let somethingWrong = "Something went wrong. Try again."
    public static let cannotReachServer = "Lune can’t reach the server. Check your connection and try again."
    static let serverFault = "Something went wrong on the server. Try again."
    static let notAnswering = "The server isn’t answering right now. Try again in a moment."
    static let unreadable = "The server sent something this app can’t read. Check that both are up to date."
    static let signedOut = "You’ve been signed out. Sign in again."
    static let notAllowed = "You don’t have permission to do that."
    static let titleGone = "This title couldn’t be found. It may have been removed or you may no longer have access to it."
    private static let wrongLogin = "That username and password don’t match. Check both and try again."
    private static let accountOff = "This account has been turned off. Ask the person who runs this server."
    private static let codeMismatch = "That code didn’t work. Codes change every 30 seconds, so try the newest one."
    private static let onlyAdmin = "Only an admin can do that."

    private static let known: [String: String] = [
        "invalid username or password": wrongLogin,
        "invalid credentials": wrongLogin,
        "two-factor authentication code required": "Type the code from your authenticator app.",
        "invalid two-factor authentication code": codeMismatch,
        "a different profile is signed in now": "Someone switched profile somewhere else. Go back and try again.",
        "account is disabled": accountOff,
        "user is disabled": accountOff,
        "authentication required": signedOut,
        "unauthorized": signedOut,
        "server is busy; try again shortly": "The server is busy. Try again in a moment.",
        "forbidden": notAllowed,
        "insufficient permissions": notAllowed,
        "administrator privileges required": onlyAdmin,
        "admin privileges required": onlyAdmin,

        // Titles
        "access to this library is restricted": "You don’t have access to this library.",
        "access to this media resource is restricted": "You don’t have access to this title.",
        "content is restricted by parental controls": "This isn’t available on this profile.",
        "media file is unavailable on disk": "The server can’t find this title’s file. It may have been moved or its drive may be off.",
        "too many concurrent transcode sessions": "It’s already converting as many videos as it can. Try again in a few minutes.",
        "playback error": serverFault,
        "library or media item not found": titleGone,
        "media item not found": titleGone,
        "item not found": titleGone,
        "series not found": "This series couldn’t be found.",
        "library not found": "This library couldn’t be found.",
        "collection not found": "This collection couldn’t be found.",
        "resource not found": "This couldn’t be found. It may have been removed.",
        "not found": "This couldn’t be found. It may have been removed.",

        // Profiles and passwords
        "display_name must be between 1 and 64 characters": "A name needs 1 to 64 characters.",
        "display_name must be at most 64 characters": "A name can have up to 64 characters.",
        "password must be at least 8 characters": "Your password needs at least 8 characters.",
        "this profile cannot change its password": "This profile doesn’t have a password of its own.",
        "invalid current password": "That isn’t your password.",
        "profile pin required": "Type this profile’s PIN.",
        "invalid profile pin": "That PIN isn’t right.",
        "current pin or password required to change the pin": "Type your current PIN first.",
        "pin must be between 4 and 8 digits": "A PIN needs 4 to 8 digits.",
        "pin must contain only digits": "A PIN can only have digits in it.",
        "expired_token": "That code has run out. Get a new one.",
        "access_denied": "That sign-in was turned down.",

        // Requests
        "title is already in your library": "This is already in your library.",
        "title already has an active request": "Someone has already asked for this title.",
        "request cannot be modified in its current state":
            "This request has already been dealt with. Refresh to see where it is now.",
        "request is being sent right now": "This is being sent right now. Try again in a moment.",
        "request not found": "This request is no longer there. It may have been deleted.",
        "media requests are disabled": "Requests are turned off on this server.",
        "media requests are not enabled": "Requests are turned off on this server.",
        "media request operation failed": "Something went wrong. Try again in a moment.",
        "metadata provider search failed": "Couldn’t search TMDB. Try again in a moment.",

        // Watch Together
        "watch together is turned off on this server": "Watch Together is turned off on this server.",
        "that watch together room doesn't exist or has ended":
            "That code doesn’t match a room that’s open now. Check it, or ask for a new one.",
        "you aren't in this room": "You’ve left this room. Join it again to carry on.",
        "the room changed; try again": "The room changed just now. Try again.",
        "the host has locked this room": "The host has locked this room. Ask them to invite you.",
        "too many watch together rooms are active": "There are too many rooms open on this server. Try again later.",
        "this title isn't available to your profile": "You don’t have access to this title.",
        "watch together error": somethingWrong,
        "invalid watch together request": "That didn’t work. Try again.",
        "there's no one with that username you can add": "There’s no one with that username you can add.",
        "that invite has expired": "That invitation has expired.",
    ]

    /// Categories the server puts in front of the part worth reading.
    private static let categoryPrefixes = ["validation error: ", "validation failed: ", "conflict: ", "forbidden: "]

    /// A sentence for the server's `detail`. A fault's own words (5xx) are for the server's log, so
    /// only the ones listed above are shown.
    public static func sentence(forDetail detail: String, status: Int?) -> String {
        var text = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if let prefix = categoryPrefixes.first(where: { text.lowercased().hasPrefix($0) }) {
            text = String(text.dropFirst(prefix.count))
        }
        let key = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        if let sentence = known[key] { return sentence }
        if key.hasPrefix("media item not found: ") { return titleGone }

        if let status, status >= 500 {
            return [502, 503, 504].contains(status) ? notAnswering : serverFault
        }
        if key.contains("rate limit") || key.contains("too many") { return tooManyAttempts(retryAfter: nil) }
        // Nothing worth quoting: an empty answer, a web page, or only the status's own name.
        let statusName = status.map { HTTPURLResponse.localizedString(forStatusCode: $0).lowercased() }
        if key.isEmpty || key.hasPrefix("<") || key == statusName || key.hasPrefix("validation failed") {
            switch status {
            case 401: return signedOut
            case 403: return notAllowed
            case 404: return "This couldn’t be found. It may have been removed."
            default: return "That didn’t work. Try again."
            }
        }
        let sentence = text.prefix(1).uppercased() + text.dropFirst()
        return sentence.last.map { ".!?".contains($0) } == true ? sentence : sentence + "."
    }

    static func tooManyAttempts(retryAfter: TimeInterval?) -> String {
        guard let retryAfter, retryAfter > 0 else { return "Too many attempts. Wait a few minutes and try again." }
        let wait: String
        switch retryAfter {
        case ...60: wait = "a minute"
        case ...5400: wait = "\(Int(ceil(retryAfter / 60))) minutes"
        default: wait = "\(Int(ceil(retryAfter / 3600))) hours"
        }
        return "Too many attempts. Wait \(wait) and try again."
    }

    /// A request that never got an answer.
    static func sentence(for error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed:
            return "You’re offline. Check your connection and try again."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
            return "Lune can’t make a secure connection to the server. Its certificate may have expired or not be trusted."
        case .appTransportSecurityRequiresSecureConnection:
            return "This address needs to start with https://."
        case .badURL, .unsupportedURL:
            return "That address isn’t right. Check it and try again."
        default:
            return cannotReachServer
        }
    }
}
