import Foundation

/// Curated Lune celestial profile avatar keys matching `store.ValidAvatarIcons` on the Lune server,
/// mapped to bundled asset names (`profile_<key>`), crisp tvOS tab SF Symbols, and display labels.
public enum ProfileIcon: String, CaseIterable, Identifiable, Sendable, Hashable {
    case lunarHorizon = "lunar_horizon"
    case crescent = "crescent"
    case eclipse = "eclipse"
    case saturn = "saturn"
    case aurora = "aurora"
    case comet = "comet"
    case astronaut = "astronaut"
    case constellation = "constellation"
    case cosmicCat = "cosmic_cat"
    case starlightFox = "starlight_fox"

    public static let defaultKey = "lunar_horizon"
    public static let defaultIcon: ProfileIcon = .lunarHorizon

    public var id: String { rawValue }

    /// Bundled asset catalog name (`profile_<key>`).
    public var assetName: String {
        "profile_\(rawValue)"
    }

    /// Crisp SF Symbol used in tvOS `TabView` tab labels and compact chrome.
    public var sfSymbol: String {
        switch self {
        case .lunarHorizon: return "moon.haze.fill"
        case .crescent: return "moon.fill"
        case .eclipse: return "sun.max.circle.fill"
        case .saturn: return "globe.americas.fill"
        case .aurora: return "sparkles"
        case .comet: return "sparkle"
        case .astronaut: return "person.crop.circle.fill"
        case .constellation: return "star.fill"
        case .cosmicCat: return "cat.fill"
        case .starlightFox: return "pawprint.fill"
        }
    }

    /// Human-readable label shown in avatar pickers and Settings.
    public var label: String {
        switch self {
        case .lunarHorizon: return "Lunar Horizon"
        case .crescent: return "Crescent"
        case .eclipse: return "Eclipse"
        case .saturn: return "Saturn"
        case .aurora: return "Aurora"
        case .comet: return "Comet"
        case .astronaut: return "Astronaut"
        case .constellation: return "Constellation"
        case .cosmicCat: return "Cosmic Cat"
        case .starlightFox: return "Starlight Fox"
        }
    }

    /// Parses a server `avatar_icon` key (case-insensitive, trimmed).
    public init?(key: String?) {
        guard let raw = key?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty,
              let icon = ProfileIcon(rawValue: raw) else {
            return nil
        }
        self = icon
    }

    /// Resolves any server `avatar_icon` key to a valid `ProfileIcon`, defaulting to `.lunarHorizon`.
    public static func resolve(_ raw: String?) -> ProfileIcon {
        ProfileIcon(key: raw) ?? defaultIcon
    }

    /// Returns the bundled asset name (`"profile_<resolved>"`), defaulting to `"profile_lunar_horizon"`.
    public static func assetName(for raw: String?) -> String {
        resolve(raw).assetName
    }

    /// Returns the SF Symbol for tvOS `TabView` tab labels and compact chrome, defaulting to `lunar_horizon`.
    public static func navSymbol(for raw: String?) -> String {
        resolve(raw).sfSymbol
    }

    /// Returns the display label for a server `avatar_icon` key, defaulting to `"Lunar Horizon"`.
    public static func label(for raw: String?) -> String {
        resolve(raw).label
    }
}
