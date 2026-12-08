import SwiftUI
import UIKit

/// User-selectable app appearance, mirroring lune-web's `ThemePreference`
/// (`system` | `light` | `dark`). Defaults to `.system`, which follows the Apple TV's
/// Settings ▸ General ▸ Appearance (including Automatic day/night switching).
///
/// Stored per device in `UserDefaults` under `lune_tv_appearance`, like lune-web's
/// `localStorage` `lune_theme_pref`.
public enum LuneAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public static let userDefaultsKey = "lune_tv_appearance"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        #if os(tvOS)
        case .system: return "Match Apple TV"
        #else
        case .system: return "Match System"
        #endif
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var systemImage: String {
        switch self {
        #if os(tvOS)
        case .system: return "tv"
        #else
        case .system: return "circle.lefthalf.filled"
        #endif
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    /// The UIKit style applied to every window; `.unspecified` follows the system setting.
    public var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Applies this appearance to all connected windows. Overriding the window (rather than
    /// relying on `preferredColorScheme(nil)`) reliably reverts to the system style and also
    /// reaches UIKit-presented controllers.
    @MainActor
    public func apply() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = userInterfaceStyle
            }
        }
    }
}
