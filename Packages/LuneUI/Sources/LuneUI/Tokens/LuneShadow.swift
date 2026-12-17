import SwiftUI

/// Shadow tokens from lune-brand v3 (`tokens.css` › `--lune-shadow-*`): long, low and pulled up,
/// so depth reads as a lit room rather than a drop shadow.
///
/// SwiftUI shadows have no spread, so the brand's negative spread is approximated with a lower
/// opacity; the blur maps to `radius` at half its CSS value.
public extension View {
    /// The brand's `stage` shadow (`0 28px 60px -18px rgba(0, 0, 0, 0.55)`): featured pictures and
    /// opaque cards on the canvas. Softer in Light mode, where a dark pool reads as dirt.
    func luneStageShadow() -> some View {
        modifier(LuneStageShadow())
    }

    /// The lift a focused control gets on Apple TV, alongside its scale: a soft shadow under the
    /// white focus platter. No shadow when `isLifted` is `false`.
    func luneFocusLift(_ isLifted: Bool) -> some View {
        shadow(color: .black.opacity(isLifted ? 0.32 : 0), radius: 16, x: 0, y: isLifted ? 12 : 0)
    }
}

private struct LuneStageShadow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.shadow(
            color: .black.opacity(colorScheme == .light ? 0.12 : 0.45),
            radius: 30,
            x: 0,
            y: 28
        )
    }
}
