import SwiftUI
import UIKit

/// Exact sRGB color tokens from `lune-brand` design system v3.0 ("The Screen-Lit Room",
/// `tokens.json` / `tokens.css`), dark-first with the calibrated light counterparts.
///
/// The palette deliberately has no brand hue: artwork supplies every colour on screen. The only
/// saturated tokens are functional: `telemetry` (live server activity) and the status tones.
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
    public static let canvas = adaptive(dark: canvasDarkHex, light: canvasLightHex)

    static let canvasDarkHex: UInt32 = 0x09090B
    static let canvasLightHex: UInt32 = 0xF5F5F7

    /// The canvas resolved for one appearance, for drawing outside SwiftUI (the ambient wash's
    /// veil is baked into its bitmap off the main thread).
    static func canvasCGColor(dark: Bool) -> CGColor {
        uiColor(dark ? canvasDarkHex : canvasLightHex).cgColor
    }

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
    /// `#FFFFFF` (fixed) — Pure White: the primary pill, the focused white platter, progress fills,
    /// subtitles, and anything drawn on artwork or inside the always-dark player.
    public static let accent = fixed(0xFFFFFF)

    /// `#0C0D12` (fixed) — Pill Ink: labels, icons and the resume-progress track inside the white
    /// pill and on the bright focused white platter.
    public static let onAccent = fixed(0x0C0D12)

    /// `#E5E5EA` (fixed) — Pill Hover: the white pill's pressed / highlighted fill.
    public static let accentHighlight = fixed(0xE5E5EA)

    /// `#06070E` (fixed) — Scrim Ink: the near-black, faintly cool base of the eased scrims laid
    /// over artwork and video under copy. Fixed because copy on artwork is cinema-dark in both themes.
    public static let scrimInk = fixed(0x06070E)

    /// `#F5F5F7` (fixed) — Ink for badges and pills drawn on artwork over a dark translucent backing
    /// (poster badges, `Current`, runtime, `Watched`). Never adapts: the backing is dark in both themes.
    public static let onMedia = fixed(0xF5F5F7)

    /// `#64D2FF` (fixed) — Lunar Blue for badges on artwork that mark live server activity (a
    /// request downloading), legible on the dark backing in both themes. Never static content.
    public static let onMediaLive = fixed(0x64D2FF)

    /// `#F5C451` (fixed) — `warning` tone for badges on artwork (star rating), legible on the dark backing in both themes.
    public static let onMediaWarning = fixed(0xF5C451)

    /// `#FFFFFF` / light `#1D1D1F` — Strongest canvas ink for focused card titles and emphasis, and
    /// the app accent on the canvas (the brand's `text-accent`): the app tint, the Switch's on track.
    public static let inkStrong = adaptive(dark: 0xFFFFFF, light: 0x1D1D1F)

    /// `#09090B` / light `#FFFFFF` — The brand's `text-on-accent`: anything drawn on an `inkStrong`
    /// fill, such as the Switch's knob when it is on.
    public static let onInkStrong = adaptive(dark: 0x09090B, light: 0xFFFFFF)

    /// `#F5F5F7` / light `#1D1D1F` — Primary text, titles, and wordmark.
    public static let ink = adaptive(dark: 0xF5F5F7, light: 0x1D1D1F)

    /// `#A1A1A6` / light `#515154` — Secondary copy, synopses, years, and durations.
    public static let inkSecondary = adaptive(dark: 0xA1A1A6, light: 0x515154)

    /// `#7C7C82` / light `#6E6E73` — Captions, group labels, and metadata separators. Below AA for
    /// body copy on some surfaces: use `inkSecondary` where legibility matters.
    public static let inkMuted = adaptive(dark: 0x7C7C82, light: 0x6E6E73)

    // MARK: - Telemetry & Status (adaptive)
    /// `#64D2FF` / light `#0071E3` — Lunar Blue, **live server activity only** (The Live Blue Rule):
    /// a request downloading, a live Watch Together room or pending invite, an unread badge, a
    /// pairing approval being awaited, active stream / transcode telemetry. Never static content
    /// (`DUAL`, `Forced`, a request's settled status), icons, hints, labels, selection or actions.
    public static let telemetry = adaptive(dark: 0x64D2FF, light: 0x0071E3)

    /// `#30D158` / light `#157A37` — Healthy / connected / Direct Play / available status tone.
    public static let healthy = adaptive(dark: 0x30D158, light: 0x157A37)

    /// `#F5C451` / light `#945800` — Warning / degraded / needs-attention status tone.
    public static let warning = adaptive(dark: 0xF5C451, light: 0x945800)

    /// `#FF6961` / light `#D93025` — Danger / auth error / favorite heart / destructive action tone.
    public static let danger = adaptive(dark: 0xFF6961, light: 0xD93025)

    /// `#0C0D12` / light `#FFFFFF` — Text on a `danger` fill (destructive confirmation).
    public static let textOnDanger = adaptive(dark: 0x0C0D12, light: 0xFFFFFF)

    /// `#D93025` (fixed) — the brand's light danger tone, for destructive labels and icons on the
    /// bright focused white platter (≥ 4.5:1 on `#FFFFFF`).
    public static let dangerOnLight = fixed(0xD93025)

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
