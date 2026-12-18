import SwiftUI

/// SF Pro typography scale for Lune: the 10-foot living-room scale on Apple TV, Dynamic Type
/// text styles on iPhone and iPad.
///
/// The Tight Display Rule (lune-brand v3): anything 26pt or larger is bold with tracking between
/// −0.025em and −0.035em; nothing small is tracked tighter than −0.02em. One family at every
/// size, carried by weight and tracking. No uppercase kickers or eyebrows above headings.
///
/// Apply `.luneTabular()` to all durations, years, episode codes, counts,
/// resolution/bitrate badges, and player timecodes.
public enum LuneFont {
    #if os(tvOS)
    /// 64pt Bold — Full-bleed Home Hero & Detail title (tracking: `-2.2`, ≈ −0.035em).
    public static let heroTitle = Font.system(size: 64, weight: .bold)

    /// 38pt Bold — Player and overlay titles over video (tracking: `-1.1`, ≈ −0.03em).
    public static let overlayTitle = Font.system(size: 38, weight: .bold)

    /// 40pt Bold — Headline of a sign-in, pairing or setup card (tracking: `-1.2`, ≈ −0.03em).
    public static let onboardingTitle = Font.system(size: 40, weight: .bold)

    /// 32pt SemiBold — Shelf headers such as "Continue Watching" and "Recently Added" (tracking: `-0.6`).
    public static let sectionTitle = Font.system(size: 32, weight: .semibold)

    /// 23pt Medium — Poster and Series card primary label (tracking: `-0.2`).
    public static let cardTitle = Font.system(size: 23, weight: .medium)

    /// 22pt Medium — Dot-joined meta lines (`LuneMetaLine`) and context lines on artwork.
    public static let meta = Font.system(size: 22, weight: .medium)

    /// 19pt Regular — Card metadata (`S01E04 · 48m`, `2024 · 12 eps`).
    public static let cardSubtitle = Font.system(size: 19, weight: .regular)

    /// 27pt Regular — Detail overview and synopsis copy.
    public static let body = Font.system(size: 27, weight: .regular)

    /// 18pt SemiBold — Technical & metadata pills (`4K`, `HDR`, `DV`, `DUAL`, ratings; tracking: `+0.4`).
    public static let pill = Font.system(size: 18, weight: .semibold)

    /// 76pt Bold — RFC 8628 device pairing code (`ABCD-1234`; tracking: `+12`).
    public static let pairingCode = Font.system(size: 76, weight: .bold)
    #else
    // iPhone / iPad: the same hierarchy on Dynamic Type text styles, so every screen scales with
    // the user's text size.

    /// Title 1 Bold — Home hero & detail title.
    public static let heroTitle = Font.title.weight(.bold)

    /// Title 2 Bold — Player and overlay titles over video.
    public static let overlayTitle = Font.title2.weight(.bold)

    /// Title 2 Bold — Headline of a sign-in, pairing or setup card.
    public static let onboardingTitle = Font.title2.weight(.bold)

    /// Title 3 SemiBold — Shelf headers ("Continue Watching", "Recently Added").
    public static let sectionTitle = Font.title3.weight(.semibold)

    /// Subheadline Medium — Poster and backdrop card primary label.
    public static let cardTitle = Font.subheadline.weight(.medium)

    /// Subheadline Medium — Dot-joined meta lines (`LuneMetaLine`) and context lines on artwork.
    public static let meta = Font.subheadline.weight(.medium)

    /// Caption 1 — Card metadata (`S01E04 · 48m`).
    public static let cardSubtitle = Font.caption

    /// Body — Detail overview and synopsis copy.
    public static let body = Font.body

    /// Caption 1 SemiBold — Technical pills and chips.
    public static let pill = Font.caption.weight(.semibold)

    /// 34pt Bold — device pairing code entry / display.
    public static let pairingCode = Font.system(size: 34, weight: .bold, design: .monospaced)
    #endif

    /// Recommended letter-spacing constants matching the type scale.
    public enum Tracking {
        #if os(tvOS)
        public static let heroTitle: CGFloat = -2.2
        public static let overlayTitle: CGFloat = -1.1
        public static let onboardingTitle: CGFloat = -1.2
        public static let sectionTitle: CGFloat = -0.6
        public static let cardTitle: CGFloat = -0.2
        public static let pill: CGFloat = 0.4
        public static let pairingCode: CGFloat = 12
        #else
        public static let heroTitle: CGFloat = -0.9
        public static let overlayTitle: CGFloat = -0.6
        public static let onboardingTitle: CGFloat = -0.6
        public static let sectionTitle: CGFloat = -0.4
        public static let cardTitle: CGFloat = -0.1
        public static let pill: CGFloat = 0.3
        public static let pairingCode: CGFloat = 6
        #endif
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
