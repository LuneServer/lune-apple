import Foundation

public struct WebVTTStyledSpan: Sendable, Hashable {
    public let text: String
    public let isItalic: Bool
    public let isBold: Bool
    public let isUnderlined: Bool

    public init(text: String, isItalic: Bool = false, isBold: Bool = false, isUnderlined: Bool = false) {
        self.text = text
        self.isItalic = isItalic
        self.isBold = isBold
        self.isUnderlined = isUnderlined
    }
}

public struct WebVTTCue: Sendable, Hashable, Identifiable {
    public var id: String { "\(startTime)-\(endTime)-\(plainText.hashValue)" }
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let rawText: String
    public let plainText: String
    public let spans: [WebVTTStyledSpan]

    public init(
        startTime: TimeInterval,
        endTime: TimeInterval,
        rawText: String,
        plainText: String,
        spans: [WebVTTStyledSpan]
    ) {
        self.startTime = startTime
        self.endTime = endTime
        self.rawText = rawText
        self.plainText = plainText
        self.spans = spans
    }
}

public enum WebVTTParser {
    /// Parses a WebVTT document into time-sorted `WebVTTCue` values.
    public static func parse(_ input: String) -> [WebVTTCue] {
        let normalized = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var cues: [WebVTTCue] = []
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("WEBVTT") || line.hasPrefix("NOTE") || line.hasPrefix("STYLE") || line.hasPrefix("REGION") {
                if line.hasPrefix("NOTE") || line.hasPrefix("STYLE") || line.hasPrefix("REGION") {
                    i += 1
                    while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        i += 1
                    }
                } else {
                    i += 1
                }
                continue
            }

            // Optional cue identifier line before the timestamp line.
            var timingLine = line
            if !timingLine.contains("-->") {
                i += 1
                guard i < lines.count else { break }
                timingLine = lines[i].trimmingCharacters(in: .whitespaces)
                if !timingLine.contains("-->") {
                    i += 1
                    continue
                }
            }

            guard let (start, end) = parseTimingLine(timingLine) else {
                i += 1
                continue
            }

            i += 1
            var textLines: [String] = []
            while i < lines.count {
                let textLine = lines[i]
                if textLine.trimmingCharacters(in: .whitespaces).isEmpty {
                    break
                }
                textLines.append(textLine)
                i += 1
            }

            let rawText = textLines.joined(separator: "\n")
            if !rawText.isEmpty {
                let spans = parseStyledSpans(rawText)
                let plainText = spans.map(\.text).joined()
                cues.append(
                    WebVTTCue(
                        startTime: start,
                        endTime: end,
                        rawText: rawText,
                        plainText: plainText,
                        spans: spans
                    )
                )
            }
            i += 1
        }

        cues.sort { $0.startTime < $1.startTime }
        return cues
    }

    /// Returns all cues active at `time` (seconds).
    public static func activeCues(in cues: [WebVTTCue], at time: TimeInterval) -> [WebVTTCue] {
        cues.filter { time >= $0.startTime && time <= $0.endTime }
    }

    /// Parses a WebVTT timestamp (`HH:MM:SS.mmm` or `MM:SS.mmm`, also tolerating comma decimal separators).
    public static func parseTimestamp(_ raw: String) -> TimeInterval? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        let parts = cleaned.split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }

        if parts.count == 3 {
            guard let hours = Double(parts[0]),
                  let minutes = Double(parts[1]),
                  let seconds = Double(parts[2]) else {
                return nil
            }
            return hours * 3600.0 + minutes * 60.0 + seconds
        } else {
            guard let minutes = Double(parts[0]),
                  let seconds = Double(parts[1]) else {
                return nil
            }
            return minutes * 60.0 + seconds
        }
    }

    private static func parseTimingLine(_ line: String) -> (TimeInterval, TimeInterval)? {
        let components = line.components(separatedBy: "-->")
        guard components.count == 2 else { return nil }
        let startRaw = components[0].trimmingCharacters(in: .whitespaces)
        // End timestamp may be followed by cue settings (e.g. `align:middle line:90%`).
        let endRaw = components[1]
            .trimmingCharacters(in: .whitespaces)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map(String.init) ?? ""
        guard let start = parseTimestamp(startRaw),
              let end = parseTimestamp(endRaw),
              end >= start else {
            return nil
        }
        return (start, end)
    }

    /// Parses `<i>`, `<b>`, `<u>` formatting tags while stripping unknown/voice/timestamp tags cleanly.
    public static func parseStyledSpans(_ raw: String) -> [WebVTTStyledSpan] {
        var spans: [WebVTTStyledSpan] = []
        var italicDepth = 0
        var boldDepth = 0
        var underlineDepth = 0
        var buffer = ""

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            let decoded = decodeHTMLEntities(buffer)
            if !decoded.isEmpty {
                spans.append(
                    WebVTTStyledSpan(
                        text: decoded,
                        isItalic: italicDepth > 0,
                        isBold: boldDepth > 0,
                        isUnderlined: underlineDepth > 0
                    )
                )
            }
            buffer = ""
        }

        var index = raw.startIndex
        while index < raw.endIndex {
            let ch = raw[index]
            if ch == "<", let closeIndex = raw[index...].firstIndex(of: ">") {
                let tagContent = String(raw[raw.index(after: index)..<closeIndex])
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased()
                flushBuffer()
                switch tagContent {
                case "i":
                    italicDepth += 1
                case "/i":
                    italicDepth = max(0, italicDepth - 1)
                case "b":
                    boldDepth += 1
                case "/b":
                    boldDepth = max(0, boldDepth - 1)
                case "u":
                    underlineDepth += 1
                case "/u":
                    underlineDepth = max(0, underlineDepth - 1)
                case "br", "br/", "br /":
                    buffer.append("\n")
                default:
                    // Strip voice `<v Name>`, class `<c.foo>`, ruby, or timestamp tags.
                    break
                }
                index = raw.index(after: closeIndex)
            } else {
                buffer.append(ch)
                index = raw.index(after: index)
            }
        }
        flushBuffer()
        return spans
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
