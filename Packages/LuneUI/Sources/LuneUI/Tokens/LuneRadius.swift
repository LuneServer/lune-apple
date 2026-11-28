import CoreFoundation

/// 10-foot corner radius scale derived from `lune-brand/tokens.json`.
public enum LuneRadius {
    /// `12pt` — Small chips, compact badges, and inline tags.
    public static let sm: CGFloat = 12

    /// `18pt` — 2:3 poster cards and medium containers.
    public static let md: CGFloat = 18

    /// `26pt` — 16:9 backdrop cards, episode stills, and modal sheets.
    public static let lg: CGFloat = 26

    /// `28pt` — Onboarding hero glass cards and featured surfaces.
    public static let hero: CGFloat = 28
}
