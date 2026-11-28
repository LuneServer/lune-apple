import SwiftUI

/// Horizontal Lune brand lockup: Horizon mark + "Lune" wordmark + optional tagline.
///
/// Matches the proportions and typography of `lune-brand/svg/lune-lockup-dark.svg`
/// (`fontWeight: 600`, `-0.025em` tracking) with no glow filters behind the wordmark.
public struct LuneLockup: View {
    public let markSize: CGFloat
    public let showTagline: Bool
    public let layout: Layout

    public enum Layout: Sendable {
        case horizontal
        case stacked
    }

    public static let brandName = "Lune"
    public static let tagline = "Your universe. Your media."

    public init(
        markSize: CGFloat = 56,
        showTagline: Bool = false,
        layout: Layout = .horizontal
    ) {
        self.markSize = markSize
        self.showTagline = showTagline
        self.layout = layout
    }

    private var wordmarkFontSize: CGFloat {
        // Matches lune-lockup-dark.svg ratio (36pt wordmark next to ~56pt scaled mark).
        markSize * (36.0 / 56.0)
    }

    private var taglineFontSize: CGFloat {
        max(18, wordmarkFontSize * 0.46)
    }

    public var body: some View {
        switch layout {
        case .horizontal:
            VStack(alignment: .leading, spacing: showTagline ? markSize * 0.18 : 0) {
                HStack(spacing: markSize * 0.24) {
                    LuneHorizonMark(size: markSize, includeClearspace: false)
                    wordmark
                }
                if showTagline {
                    taglineText
                }
            }
            .padding(markSize * 0.25)

        case .stacked:
            VStack(spacing: markSize * 0.20) {
                LuneHorizonMark(size: markSize, includeClearspace: false)
                VStack(spacing: markSize * 0.10) {
                    wordmark
                    if showTagline {
                        taglineText
                    }
                }
            }
            .padding(markSize * 0.25)
        }
    }

    private var wordmark: some View {
        Text(Self.brandName)
            .font(.system(size: wordmarkFontSize, weight: .semibold))
            .tracking(-wordmarkFontSize * 0.025)
            .foregroundStyle(LuneColor.ink)
    }

    private var taglineText: some View {
        Text(Self.tagline)
            .font(.system(size: taglineFontSize, weight: .regular))
            .foregroundStyle(LuneColor.inkSecondary)
    }
}
