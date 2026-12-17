import SwiftUI

/// A quiet tinted label for static facts about a title: ratings and technical specs (`TV-14`, `4K`,
/// `HDR10`, `5.1`, an edition, `3/6 Watched`), the server a sign-in screen talks to.
///
/// Not glass (lune-brand v3, The Glass Over Pictures Rule): glass belongs to controls and floating
/// chrome, and a row of glass bubbles turns metadata into a toolbar. A chip is a flat `tone` fill
/// at 10% with the brand's small `chip` radius, so it reads the same on the canvas and on a scrimmed
/// artwork band. Not focusable and not interactive.
public struct LuneChip: View {
    private let text: String
    private let systemImage: String?
    private let foregroundColor: Color

    /// - Parameters:
    ///   - text: The label. Numerals are tabular.
    ///   - systemImage: An optional SF Symbol drawn before the label at a small scale.
    ///   - foregroundColor: Label ink: `ink` by default, `inkSecondary` for a quieter fact, or a
    ///     status tone when the chip states one (always with words, never colour alone).
    public init(
        _ text: String,
        systemImage: String? = nil,
        foregroundColor: Color = LuneColor.ink
    ) {
        self.text = text
        self.systemImage = systemImage
        self.foregroundColor = foregroundColor
    }

    #if os(tvOS)
    private static let horizontalPadding: CGFloat = 10
    private static let verticalPadding: CGFloat = 3
    private static let iconSpacing: CGFloat = 7
    #else
    private static let horizontalPadding: CGFloat = 6
    private static let verticalPadding: CGFloat = 2
    private static let iconSpacing: CGFloat = 4
    #endif

    public var body: some View {
        HStack(spacing: Self.iconSpacing) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
            }
            Text(text)
                .tracking(LuneFont.Tracking.pill)
                .luneTabular()
        }
        // The brand's small spec-badge size (lune-brand v3, Rating & Spec Chips): quieter than the
        // meta line beside it, so a row of chips doesn't outweigh the title or re-wrap.
        .font(LuneFont.pill)
        .foregroundStyle(foregroundColor)
        .lineLimit(1)
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, Self.verticalPadding)
        .background(
            LuneColor.tone.opacity(0.10),
            in: RoundedRectangle(cornerRadius: LuneRadius.chip, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}
