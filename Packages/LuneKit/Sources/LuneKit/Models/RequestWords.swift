import Foundation

/// What a request's status is called, where it belongs in a list, and why it couldn't be sent: the
/// same words as the web client (`web/src/lib/requestStatus.ts`), for every screen in both apps.
public struct RequestStatusText: Sendable, Equatable {
    public enum Tone: Sendable {
        /// Happening this moment.
        case live
        case healthy
        case warning
        case danger
        case idle
    }

    public let label: String
    public let tone: Tone
    public let detail: String?

    public init(_ label: String, _ tone: Tone, detail: String? = nil) {
        self.label = label
        self.tone = tone
        self.detail = detail
    }
}

/// The three lists under "My requests". A status this app doesn't know yet is still on its way.
public enum RequestSection: CaseIterable, Sendable {
    case onTheWay
    case ready
    case notAdded

    public init(status: String) {
        switch status {
        case "available": self = .ready
        case "declined", "failed": self = .notAdded
        default: self = .onTheWay
        }
    }

    public var title: String {
        switch self {
        case .onTheWay: "On the way"
        case .ready: "Ready to watch"
        case .notAdded: "Not added"
        }
    }
}

extension MediaRequestDTO {
    /// Being sent to Radarr or Sonarr this moment, and not turned down meanwhile.
    public var isBeingSent: Bool { sending == true && status != "declined" }

    /// The app this was, or would be, sent to.
    public var serviceName: String {
        if externalService?.hasPrefix("radarr") == true { return "Radarr" }
        if externalService?.hasPrefix("sonarr") == true { return "Sonarr" }
        return mediaType == "movie" ? "Radarr" : "Sonarr"
    }

    /// What the person who asked reads about their own request.
    public func requesterText(now: Date = Date()) -> RequestStatusText {
        let asked = "You asked \(RequestWords.timeAgo(createdAt, now: now, inSentence: true))"
        let reviewed = reviewedAt.map { RequestWords.timeAgo($0, now: now, inSentence: true) }
        if isBeingSent { return RequestStatusText("Approved", .live, detail: "It’s being sent for download now.") }
        switch status {
        case "pending":
            return RequestStatusText("Waiting for approval", .warning, detail: asked)
        case "processing":
            if let reviewer = reviewedByName, reviewedBy != userID {
                return RequestStatusText(
                    "Downloading", .live,
                    detail: "Approved by \([reviewer, reviewed].compactMap(\.self).joined(separator: ", "))"
                )
            }
            return RequestStatusText("Downloading", .live, detail: asked)
        case "approved":
            return RequestStatusText("Approved", .idle, detail: "Not ready yet. It’s added when a copy turns up.")
        case "available":
            return RequestStatusText("Added \(RequestWords.timeAgo(updatedAt, now: now, inSentence: true))", .healthy)
        case "declined":
            let by = [reviewedByName, reviewed].compactMap(\.self).joined(separator: ", ")
            let detail = [RequestWords.quoted(statusNote), by.isEmpty ? nil : (RequestWords.quoted(statusNote) == nil ? "By \(by)" : by)]
                .compactMap(\.self).joined(separator: " ")
            return RequestStatusText("Declined", .danger, detail: detail.isEmpty ? nil : detail)
        case "failed":
            return RequestStatusText(
                "Couldn’t be sent to the download app", .danger,
                detail: "The admin has been told. There is nothing you need to do."
            )
        default:
            return RequestStatusText("Asked for", .idle, detail: asked)
        }
    }

    /// What an admin reads about anyone's request.
    public func adminText(now: Date = Date()) -> RequestStatusText {
        if isBeingSent { return RequestStatusText("Being sent to \(serviceName)", .live) }
        switch status {
        case "pending":
            return RequestStatusText("Waiting for you", .warning)
        case "processing":
            return RequestStatusText("Downloading", .live)
        case "approved":
            return (externalID ?? 0) > 0
                ? RequestStatusText("Sent to \(serviceName)", .idle, detail: "Not downloading yet")
                : RequestStatusText("Approved", .idle, detail: "Waiting for you to add it")
        case "available":
            return RequestStatusText("Added \(RequestWords.timeAgo(updatedAt, now: now, inSentence: true))", .healthy)
        case "declined":
            if (externalID ?? 0) > 0 {
                let still = "\(serviceName) already has it and may still download it. To stop that, remove it in \(serviceName)."
                return RequestStatusText(
                    "Declined", .idle, detail: [RequestWords.quoted(statusNote), still].compactMap(\.self).joined(separator: " ")
                )
            }
            return RequestStatusText("Declined", .idle, detail: RequestWords.quoted(statusNote) ?? reviewedByName.map { "By \($0)" })
        case "failed":
            return RequestStatusText(RequestWords.failureReason(note: statusNote, service: serviceName), .danger)
        default:
            return RequestStatusText("Open", .idle)
        }
    }
}

public enum RequestWords {
    /// The one line for a title in Discover that has been asked for.
    public static func discoverText(status: String, isAdmin: Bool) -> RequestStatusText {
        switch status {
        case "pending": RequestStatusText("Waiting for approval", .warning)
        case "processing": RequestStatusText("Downloading", .live)
        case "approved": RequestStatusText("Approved", .idle)
        case "available": RequestStatusText("Ready to watch", .healthy)
        case "declined": RequestStatusText("Declined", .danger)
        case "failed":
            isAdmin
                ? RequestStatusText("Couldn’t be sent", .danger)
                : RequestStatusText("Waiting for the admin", .warning)
        default: RequestStatusText("Asked for", .idle)
        }
    }

    /// Radarr's or Sonarr's error in a few plain words.
    public static func failureReason(note: String?, service: String) -> String {
        let note = (note ?? "").lowercased()
        func has(_ pattern: String) -> Bool { note.range(of: pattern, options: .regularExpression) != nil }
        if has("already been added|already exists") { return "\(service) already has this title" }
        if has("http 40[13]\\b") { return "\(service) didn’t accept the API key" }
        if has("api key is required|url is required|invalid url|url must use|must be configured") {
            return "\(service) isn’t fully set up"
        }
        if has("returned no series|http 404\\b") { return "\(service) couldn’t find this title" }
        if has("http 4\\d\\d\\b") { return "\(service) turned it down" }
        if has("http 5\\d\\d\\b|deadline exceeded|timeout|timed out|connection re(fused|set)|no such host|unreachable|dial tcp|\\beof\\b") {
            return "\(service) didn’t answer"
        }
        return "Couldn’t be sent to \(service)"
    }

    /// Declined requests the person has asked for again since are left out; the newer one is the answer.
    public static func withoutReplaced(_ requests: [MediaRequestDTO]) -> [MediaRequestDTO] {
        var newest: [String: Date] = [:]
        for request in requests {
            let key = "\(request.mediaType):\(request.tmdbID)"
            newest[key] = max(newest[key] ?? .distantPast, request.createdAt)
        }
        return requests.filter {
            $0.status != "declined" || $0.createdAt >= newest["\($0.mediaType):\($0.tmdbID)"] ?? .distantPast
        }
    }

    /// "10 minutes ago", "an hour ago", "yesterday", "3 days ago", then a date. With `inSentence`
    /// the date reads "on 12 March".
    public static func timeAgo(_ date: Date, now: Date = Date(), inSentence: Bool = false, calendar: Calendar = .current) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return minutes == 1 ? "a minute ago" : "\(minutes) minutes ago" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        let hours = minutes / 60
        if days == 0 || hours < 6 { return hours == 1 ? "an hour ago" : "\(hours) hours ago" }
        if days == 1 { return "yesterday" }
        if days < 30 { return "\(days) days ago" }
        var style = Date.FormatStyle(calendar: calendar).day().month(.wide)
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) { style = style.year() }
        let text = date.formatted(style)
        return inSentence ? "on \(text)" : text
    }

    static func quoted(_ note: String?) -> String? {
        guard let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else { return nil }
        return "“\(note)”"
    }
}
