import SwiftUI

/// Title-page hero display sizes (lune-brand Detail archetype, lune-web's `heroTitleClass`): a
/// short title is set very large, a long one smaller, so a long title wraps to two lines instead of
/// four. Bold with tight tracking (The Tight Display Rule).
public extension LuneFont {
    /// Title length bands for the title-page hero.
    enum DetailTitleLength: Sendable, Hashable {
        /// Up to 16 characters ("Dune", "The Bear").
        case short
        /// 17 to 30 characters.
        case medium
        /// Over 30 characters.
        case long

        public init(_ title: String) {
            switch title.count {
            case ...16: self = .short
            case ...30: self = .medium
            default: self = .long
            }
        }
    }

    /// Point size of a title-page hero title at the default text size.
    ///
    /// - tvOS (10-foot): 96 / 76 / 60pt.
    /// - iPad and other regular widths: 64 / 52 / 42pt.
    /// - iPhone (compact width): 38 / 32 / 28pt.
    ///
    /// On iPhone and iPad the size scales with Dynamic Type (see `luneDetailTitle(_:)`).
    static func detailTitleSize(_ length: DetailTitleLength, regularWidth: Bool = true) -> CGFloat {
        #if os(tvOS)
        switch length {
        case .short: return 96
        case .medium: return 76
        case .long: return 60
        }
        #else
        switch (length, regularWidth) {
        case (.short, true): return 64
        case (.medium, true): return 52
        case (.long, true): return 42
        case (.short, false): return 38
        case (.medium, false): return 32
        case (.long, false): return 28
        }
        #endif
    }

    /// Tracking of the title-page hero title as a fraction of its size (−0.035em).
    static let detailTitleTrackingEm: CGFloat = -0.035
}

public extension View {
    /// Styles a title-page hero title: bold, tightly tracked, sized by the length of `title`.
    /// On iPhone and iPad the size follows Dynamic Type (relative to Large Title).
    func luneDetailTitle(_ title: String) -> some View {
        modifier(LuneDetailTitleStyle(length: LuneFont.DetailTitleLength(title)))
    }
}

private struct LuneDetailTitleStyle: ViewModifier {
    let length: LuneFont.DetailTitleLength

    #if os(tvOS)
    func body(content: Content) -> some View {
        let size = LuneFont.detailTitleSize(length)
        content
            .font(.system(size: size, weight: .bold))
            .tracking(size * LuneFont.detailTitleTrackingEm)
    }
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Dynamic Type multiplier (1 at the default text size).
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        // Capped so the largest accessibility sizes still leave room for the actions.
        let size = LuneFont.detailTitleSize(length, regularWidth: sizeClass == .regular) * min(scale, 1.6)
        content
            .font(.system(size: size, weight: .bold))
            .tracking(size * LuneFont.detailTitleTrackingEm)
    }
    #endif
}
