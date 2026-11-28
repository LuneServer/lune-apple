import Foundation

public enum LuneDateCoding {
    // Hoisted: every DTO date goes through here, so don't rebuild the styles per value.
    private static let fractionalStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeSecondStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    /// Parses RFC 3339 timestamps with optional fractional seconds (Go `time.Time` format).
    public static func parseRFC3339(_ string: String) -> Date? {
        if let date = try? fractionalStyle.parse(string) {
            return date
        }
        if let date = try? wholeSecondStyle.parse(string) {
            return date
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    /// Formats a `Date` as RFC 3339 with fractional seconds in UTC.
    public static func formatRFC3339(_ date: Date) -> String {
        date.formatted(fractionalStyle)
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = parseRFC3339(raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid RFC 3339 date string: \(raw)"
                )
            }
            return date
        }
        return decoder
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatRFC3339(date))
        }
        return encoder
    }
}
