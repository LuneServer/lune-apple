import CoreFoundation

/// Shared 10-foot layout spacing constants for Lune on Apple TV.
///
/// Keeps breathing room between headers and focus-expanding Liquid Glass pills / inputs
/// uniform across onboarding, Settings, and sheets.
public enum LuneSpacing {
    /// `16pt` — Gap between a field or section label and a tvOS input/button pill below it.
    public static let fieldHeaderToControl: CGFloat = 16

    /// `24pt` — Vertical gap between stacked form field groups.
    public static let fieldGroupGap: CGFloat = 24

    /// `10pt` — Additional bottom padding on native tvOS `Form` `Section` headers.
    public static let formSectionHeaderBottom: CGFloat = 10

    /// `14pt` — Additional top padding on subsequent native tvOS `Form` `Section` headers.
    public static let formSectionHeaderTop: CGFloat = 14

    /// `30pt` — Horizontal inset of the 6-column poster grid on a tab's root page (Libraries,
    /// My List), which lays out inside the 80pt tvOS safe area: 6 × 250 + 5 × 40 + 2 × 30 = 1760pt,
    /// exactly the 1920 − 2 × 80 safe width, so posters sit 110pt from the screen edge.
    ///
    /// Never let a tab root's content be wider than the safe area (an 80pt inset makes this grid
    /// 1860pt). The `.sidebarAdaptable` TabView then widens and shifts that tab's content container,
    /// and every page pushed in the tab inherits the shifted frame: detail pages opened from the
    /// library showed a ~130pt strip on the left with the whole page moved right.
    public static let tabRootGridInset: CGFloat = 30
}
