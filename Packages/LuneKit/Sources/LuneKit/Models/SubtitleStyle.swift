import Foundation

/// The user's synced subtitle appearance (`UserPreferences.subtitle_style` in `lune`).
///
/// The server omits it until it is first saved, and a preferences `PATCH` that leaves it out keeps
/// the stored value. Clients render `SubtitleStyle.default` (the original look) when it is absent.
public struct SubtitleStyle: Codable, Sendable, Hashable {
    public enum Size: String, Codable, Sendable, CaseIterable, Identifiable {
        case small
        case medium
        case large

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .small: return "Small"
            case .medium: return "Medium"
            case .large: return "Large"
            }
        }
    }

    public enum Color: String, Codable, Sendable, CaseIterable, Identifiable {
        case white
        case yellow
        case cyan
        case green
        case magenta

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .white: return "White"
            case .yellow: return "Yellow"
            case .cyan: return "Cyan"
            case .green: return "Green"
            case .magenta: return "Magenta"
            }
        }
    }

    public var size: Size
    public var color: Color
    /// Dark translucent box behind each cue.
    public var background: Bool
    /// Thin black outline around the glyphs.
    public var outline: Bool

    /// Matches the look every client rendered before the setting existed.
    public static let `default` = SubtitleStyle(size: .medium, color: .white, background: true, outline: false)

    public init(size: Size, color: Color, background: Bool, outline: Bool) {
        self.size = size
        self.color = color
        self.background = background
        self.outline = outline
    }

    /// Lenient: an unknown size or colour (from a newer server) falls back to the default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawSize = try c.decodeIfPresent(String.self, forKey: .size)?.lowercased()
        let rawColor = try c.decodeIfPresent(String.self, forKey: .color)?.lowercased()
        self.size = rawSize.flatMap(Size.init(rawValue:)) ?? Self.default.size
        self.color = rawColor.flatMap(Color.init(rawValue:)) ?? Self.default.color
        self.background = try c.decodeIfPresent(Bool.self, forKey: .background) ?? Self.default.background
        self.outline = try c.decodeIfPresent(Bool.self, forKey: .outline) ?? Self.default.outline
    }

    enum CodingKeys: String, CodingKey {
        case size, color, background, outline
    }
}
