import Foundation

/// How Lune writes an episode: `S1 E2`, `E5` without a season, `EP 5` with only an absolute
/// number. Shared by both apps and the Top Shelf, matching lune-web. Display text only.
public enum EpisodeCode {
    public static func format(season: Int?, episode: Int?, absolute: Int? = nil) -> String? {
        if let season, let episode { return "S\(season) E\(episode)" }
        if let episode { return "E\(episode)" }
        if let absolute { return "EP \(absolute)" }
        return nil
    }

    /// The code with a non-breaking space, for text that can wrap. Never compare or store it.
    public static func unbreakable(_ code: String) -> String {
        code.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// Whether an episode title only repeats `code` (the server names an untitled episode
    /// `S01E02`), ignoring case, spaces, punctuation and leading zeros.
    public static func isRepeated(by title: String, code: String) -> Bool {
        let title = comparisonKey(title)
        var key = comparisonKey(code)
        if title == key { return true }
        // An absolute number is also written `E05`.
        guard key.hasPrefix("ep") else { return false }
        key.remove(at: key.index(after: key.startIndex))
        return title == key
    }

    private static func comparisonKey(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "(?<![0-9])0+(?=[0-9])", with: "", options: .regularExpression)
            .filter { $0.isLetter || $0.isNumber }
    }
}
