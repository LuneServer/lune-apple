import SwiftUI

/// 10-foot living-room SF Pro typography scale for Lune on Apple TV.
///
/// Apply `.luneTabular()` to all durations, years, episode codes, counts,
/// resolution/bitrate badges, and player timecodes.
public enum LuneFont {
    /// 64pt SemiBold — Full-bleed Home Hero & Detail title (recommended tracking: `-1.5`).
    public static let heroTitle = Font.system(size: 64, weight: .semibold)

    /// 32pt SemiBold — Shelf headers such as "Continue Watching" and "Recently Added" (tracking: `-0.5`).
    public static let sectionTitle = Font.system(size: 32, weight: .semibold)

    /// 23pt Medium — Poster and Series card primary label (tracking: `-0.2`).
    public static let cardTitle = Font.system(size: 23, weight: .medium)

    /// 19pt Regular — Card metadata (`S01E04 · 48m`, `2024 · 12 eps`).
    public static let cardSubtitle = Font.system(size: 19, weight: .regular)

    /// 27pt Regular — Detail overview and synopsis copy.
    public static let body = Font.system(size: 27, weight: .regular)

    /// 18pt SemiBold — Technical & metadata pills (`4K`, `HDR`, `DV`, `DUAL`, ratings; tracking: `+0.4`).
    public static let pill = Font.system(size: 18, weight: .semibold)

    /// 76pt Bold — RFC 8628 device pairing code (`ABCD-1234`; tracking: `+12`).
    public static let pairingCode = Font.system(size: 76, weight: .bold)

    /// Recommended letter-spacing constants matching the 10-foot scale.
    public enum Tracking {
        public static let heroTitle: CGFloat = -1.5
        public static let sectionTitle: CGFloat = -0.5
        public static let cardTitle: CGFloat = -0.2
        public static let pill: CGFloat = 0.4
        public static let pairingCode: CGFloat = 12
    }
}

public extension View {
    /// Enables tabular numerals (`monospacedDigit`) for durations, years,
    /// episode codes, counts, badges, and timecodes.
    func luneTabular() -> some View {
        monospacedDigit()
    }
}

public extension Text {
    /// Enables tabular numerals (`monospacedDigit`) on `Text` values.
    func luneTabular() -> Text {
        monospacedDigit()
    }
}
