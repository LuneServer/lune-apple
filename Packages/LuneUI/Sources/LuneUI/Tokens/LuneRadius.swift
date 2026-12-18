import CoreFoundation

/// Corner radius scale derived from `lune-brand/tokens.json`, sized for the 10-foot Apple TV
/// canvas (the brand ladder is in web px: chip 4 · control 12 · poster 16 · sheet 24 · card 28).
public enum LuneRadius {
    /// Rating and technical spec chips (`4K`, `HDR`, `DUAL`, `TV-14`, IMDb): the brand's `chip`.
    #if os(tvOS)
    public static let chip: CGFloat = 6
    #else
    public static let chip: CGFloat = 4
    #endif

    /// `12pt` — Small chips, compact badges, and inline tags.
    public static let sm: CGFloat = 12

    /// 2:3 poster cards and medium containers: the brand's `poster` (`16`), scaled to `18pt` for
    /// the 10-foot canvas.
    #if os(tvOS)
    public static let md: CGFloat = 18
    #else
    public static let md: CGFloat = 16
    #endif

    /// 16:9 backdrop cards and episode stills: the brand's `still` (`20`), scaled to `26pt` on
    /// Apple TV.
    #if os(tvOS)
    public static let lg: CGFloat = 26
    #else
    public static let lg: CGFloat = 20
    #endif

    /// `28pt` — Onboarding hero glass cards and featured surfaces.
    public static let hero: CGFloat = 28

    /// The brand's `card`: featured pictures and opaque canvas cards such as the sign-in and
    /// pairing cards (`LuneSurfaceCard`). `28pt` on Apple TV, `24pt` on iPhone and iPad.
    #if os(tvOS)
    public static let card: CGFloat = 28
    #else
    public static let card: CGFloat = 24
    #endif
}
