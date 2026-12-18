import SwiftUI

/// Motion tokens from lune-brand v3 (`tokens.json` › `motion`).
///
/// The Still Room Rule: every motion built on these ships with a Reduce Motion branch
/// (`@Environment(\.accessibilityReduceMotion)`): glides jump, the ambient wash swaps instead of
/// cross-fading, and copy appears without its settle.
public enum LuneMotion {
    /// `cubic-bezier(0.22, 1, 0.36, 1)` over `620ms` — a card or picture gliding into place.
    public static let stage = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.62)

    /// `cubic-bezier(0.16, 1, 0.3, 1)` over `520ms` — copy settling after its picture arrives.
    public static let settle = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.52)

    /// `cubic-bezier(0.4, 0, 0.2, 1)` over `450ms` — artwork replacing artwork (a hero's backdrop
    /// changing with focus). The room uses the same curve and length, so picture and room change
    /// together.
    public static let artworkSwap = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.45)

    /// Each new ambient-wash layer fading in fully opaque over the one showing (the layers beneath
    /// are removed only once it has settled). The brand's `700ms`, shortened to `artworkSwap` so
    /// the room no longer trails the hero picture it comes from.
    public static let ambient = artworkSwap

    /// `cubic-bezier(0.4, 0, 0.2, 1)` over `650ms` — a preview picture cross-fading to the next
    /// focused title. The leaving picture is held for `previewHold` first.
    public static let previewCrossfade = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.65)

    /// `160ms` — how long the leaving preview picture holds before the cross-fade starts.
    public static let previewHold: Duration = .milliseconds(160)

    /// `cubic-bezier(0.16, 1, 0.3, 1)` over `380ms` — preview copy settling after its picture.
    public static let previewSettle = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.38)

    /// `200ms` — the Reduce Motion stand-in for preview cross-fades: a plain dissolve, no hold.
    public static let reducedDissolve = Animation.easeInOut(duration: 0.2)

    /// `180ms` ease — fills, focus-adjacent state, theme changes.
    public static let ui = Animation.easeOut(duration: 0.18)

    /// `5000ms` — how long a reversible removal offers Undo before it commits.
    public static let undoWindow: Duration = .seconds(5)
}
