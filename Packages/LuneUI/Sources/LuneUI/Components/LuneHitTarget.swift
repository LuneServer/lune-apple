import SwiftUI

public extension View {
    /// Grows a small control's tap area to at least `minHeight` (the 44pt touch minimum) without
    /// changing how it is drawn or laid out: the hit shape is padded out, and the padding is
    /// taken back so neighbours don't move. For quiet controls whose drawn size is deliberately
    /// smaller, like the library genre chips and the episode page's series breadcrumb.
    ///
    /// - Parameter drawnHeight: The control's drawn height; the outset is half the shortfall.
    func luneHitTarget(drawnHeight: CGFloat, minHeight: CGFloat = 44) -> some View {
        let outset = max(0, (minHeight - drawnHeight) / 2)
        return padding(.vertical, outset)
            .contentShape(Rectangle())
            .padding(.vertical, -outset)
    }
}
