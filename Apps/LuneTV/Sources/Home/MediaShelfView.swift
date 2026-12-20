import SwiftUI
import LuneUI

/// Reusable `.focusSection()` horizontal media shelf with `LuneFont.sectionTitle` header,
/// optional trailing `"See all"` Liquid Glass pill at the end of the row (Right from the last card), and smooth `LazyHStack` scrolling.
struct MediaShelfView<Content: View>: View {
    let title: String
    let subtitle: String?
    let seeAllAction: (() -> Void)?
    let itemSpacing: CGFloat
    let headerSpacing: CGFloat
    let rowVerticalPadding: CGFloat
    let seeAllHeight: CGFloat
    @ViewBuilder let content: () -> Content

    /// Which card has focus now, and which one had it last. Focus entering the shelf from above or
    /// below is steered to the remembered card (the first one before the shelf has been visited),
    /// instead of the card nearest the departing card's centre, which for a wide backdrop card
    /// above a poster row is several posters along.
    @FocusState private var focusedIndex: Int?
    @State private var rememberedIndex = 0
    @Namespace private var focusNamespace

    init(
        title: String,
        subtitle: String? = nil,
        itemSpacing: CGFloat = 38,
        headerSpacing: CGFloat = 24,
        rowVerticalPadding: CGFloat = 18,
        seeAllHeight: CGFloat = 375,
        seeAllAction: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.itemSpacing = itemSpacing
        self.headerSpacing = headerSpacing
        self.rowVerticalPadding = rowVerticalPadding
        self.seeAllHeight = seeAllHeight
        self.seeAllAction = seeAllAction
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: headerSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text(title)
                    .font(LuneFont.sectionTitle)
                    .tracking(LuneFont.Tracking.sectionTitle)
                    .foregroundStyle(LuneColor.ink)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(LuneColor.inkMuted)
                        .luneTabular()
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 80)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: itemSpacing) {
                    Group(subviews: content()) { cards in
                        ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                            card
                                .focused($focusedIndex, equals: index)
                                .prefersDefaultFocus(index == rememberedIndex, in: focusNamespace)
                        }
                    }

                    // Last in the row, not in the header: a header button sits between two shelves
                    // and the focus engine's Down press would land on it instead of the next row's cards.
                    if let seeAllAction {
                        LuneSecondaryGlassButton("See all", systemImage: "chevron.right") {
                            seeAllAction()
                        }
                        .frame(height: seeAllHeight)
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, rowVerticalPadding)
            }
            .scrollClipDisabled()
        }
        .focusSection()
        .focusScope(focusNamespace)
        .onChange(of: focusedIndex) { _, index in
            if let index { rememberedIndex = index }
        }
    }
}
