import SwiftUI
import UIKit

/// Exact sRGB color tokens from `lune-brand/tokens.json` (Obsidian dark-first palette) with
/// light-mode counterparts mirroring `lune-web/src/tokens.css` `[data-theme="light"]`.
///
/// Structural, ink, and status tokens are **adaptive**: they resolve against the SwiftUI
/// environment's color scheme (driven by `LuneAppearance`), so every screen switches between
/// Cinema-Dark and Light without per-view branching. Tokens documented as *fixed* never adapt
/// because they always sit on artwork, scrims, the player, or the bright focused glass platter.
///
/// Uses explicit `.sRGB` color space so HDR/EDR displays render true neutral obsidian
/// without blue tinting.
public enum LuneColor {
    // MARK: - Surfaces & Structural (adaptive)
    /// `#09090B` / light `#F5F5F7` — Canvas behind every screen and hero scrim floor.
    public static let canvas = adaptive(dark: 0x09090B, light: 0xF5F5F7)

    /// `#141417` / light `#FFFFFF` — Surface for poster placeholders, non-glass fallbacks, and row bases.
    public static let surface = adaptive(dark: 0x141417, light: 0xFFFFFF)

    /// `#1E1E22` / light `#E8E8ED` — Elevated surface for secondary containers and card gradient highlights.
    public static let elevated = adaptive(dark: 0x1E1E22, light: 0xE8E8ED)

    /// `#2C2C31` / light `#D2D2D7` — Hairline structural divider and subtle border.
    public static let hairline = adaptive(dark: 0x2C2C31, light: 0xD2D2D7)

    /// `#FFFFFF` / light `#1D1D1F` — Neutral "tone" for translucent chrome fills and strokes on the
    /// canvas (use with `.opacity(...)`, mirroring lune-web `bg-tone/12`).
    public static let tone = adaptive(dark: 0xFFFFFF, light: 0x1D1D1F)

    // MARK: - Foreground & Ink
    /// `#FFFFFF` (fixed) — Pure White focused glass platter, progress fills, subtitles, and anything
    /// drawn on artwork or inside the always-dark player.
    public static let accent = fixed(0xFFFFFF)

    /// `#09090B` (fixed) — Obsidian ink for labels and icons on the bright focused white platter.
    public static let onAccent = fixed(0x09090B)

    /// `#F5F5F7` (fixed) — Ink for badges and pills drawn on artwork over a dark translucent backing
    /// (poster badges, `Current`, runtime, `Watched`). Never adapts: the backing is dark in both themes.
    public static let onMedia = fixed(0xF5F5F7)

    /// `#64D2FF` (fixed) — `telemetry` tone for badges on artwork (`DUAL`), legible on the dark backing in both themes.
    public static let onMediaTelemetry = fixed(0x64D2FF)

    /// `#F5C451` (fixed) — `warning` tone for badges on artwork (star rating), legible on the dark backing in both themes.
    public static let onMediaWarning = fixed(0xF5C451)

    /// `#FFFFFF` / light `#1D1D1F` — Strongest canvas ink for focused card titles and emphasis.
    public static let inkStrong = adaptive(dark: 0xFFFFFF, light: 0x1D1D1F)

    /// `#F5F5F7` / light `#1D1D1F` — Primary text, titles, and wordmark.
    public static let ink = adaptive(dark: 0xF5F5F7, light: 0x1D1D1F)

    /// `#A1A1A6` / light `#515154` — Secondary copy, synopses, years, and durations.
    public static let inkSecondary = adaptive(dark: 0xA1A1A6, light: 0x515154)

    /// `#7C7C82` / light `#6E6E73` — Captions, eyebrows, and metadata separators.
    public static let inkMuted = adaptive(dark: 0x7C7C82, light: 0x6E6E73)

    // MARK: - Telemetry & Status (adaptive)
    /// `#64D2FF` / light `#0071E3` — Restrained telemetry only: `DUAL` audio, request status, live / hardware status. Never eyebrows, watched counts or active toggles.
    public static let telemetry = adaptive(dark: 0x64D2FF, light: 0x0071E3)

    /// `#30D158` / light `#1D8F44` — Healthy / connected / Direct Play / available status tone.
    public static let healthy = adaptive(dark: 0x30D158, light: 0x1D8F44)

    /// `#F5C451` / light `#B27000` — Warning / transcoding / pending status tone.
    public static let warning = adaptive(dark: 0xF5C451, light: 0xB27000)

    /// `#FF6961` / light `#D93025` — Danger / auth error / favorite heart / destructive action tone.
    public static let danger = adaptive(dark: 0xFF6961, light: 0xD93025)

    /// `#C80014` (fixed) — High-contrast crimson for destructive labels and icons on bright focused white/glass platters.
    public static let dangerOnLight = fixed(0xC80014)

    // MARK: - Horizon Mark Gradient Stops (adaptive, `lune-mark.svg` / `lune-mark-light.svg`)
    /// `#FFFFFF` / light `#1D1D1F` — Top stop of the Horizon mark metallic gradient.
    public static let horizonStart = adaptive(dark: 0xFFFFFF, light: 0x1D1D1F)

    /// `#E5E5EA` / light `#3A3A3E` — Mid-stop of the Horizon mark metallic gradient.
    public static let horizonMid = adaptive(dark: 0xE5E5EA, light: 0x3A3A3E)

    /// `#9A9AA3` / light `#6E6E73` — Lower stop of the Horizon mark metallic gradient.
    public static let horizonEnd = adaptive(dark: 0x9A9AA3, light: 0x6E6E73)

    // MARK: - Builders

    private static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1
        )
    }

    private static func fixed(_ hex: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1
        )
    }

    private static func adaptive(dark: UInt32, light: UInt32) -> Color {
        let darkColor = uiColor(dark)
        let lightColor = uiColor(light)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ? lightColor : darkColor
        })
    }
}
