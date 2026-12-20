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

    /// Where focus is in the row: a card, by identity, or the trailing See all.
    private enum ShelfFocus: Hashable {
        case card(Subview.ID)
        case seeAll
    }

    /// Focus now, and where it was last. Up or Down into the shelf lands on the remembered card, or
    /// the first one if the shelf hasn't been visited or that card has left the row. Left to itself
    /// the focus engine picks the card nearest the departing card's centre, which below a wide
    /// Continue Watching card is several posters along.
    @FocusState private var focus: ShelfFocus?
    @State private var lastFocus: ShelfFocus?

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
        Group(subviews: content()) { cards in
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
                        ForEach(cards) { card in
                            card
                                .focused($focus, equals: .card(card.id))
                        }

                        // Last in the row, not in the header: a header button sits between two shelves
                        // and the focus engine's Down press would land on it instead of the next row's cards.
                        if let seeAllAction {
                            LuneSecondaryGlassButton("See all", systemImage: "chevron.right") {
                                seeAllAction()
                            }
                            .frame(height: seeAllHeight)
                            .focused($focus, equals: .seeAll)
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, rowVerticalPadding)
                }
                .scrollClipDisabled()
            }
            .focusSection()
            // `.userInitiated` applies it to directional moves into the shelf too, not only when focus
            // is first placed or reset (all `prefersDefaultFocus` covered, so it never steered Down).
            .defaultFocus($focus, entryFocus(in: cards), priority: .userInitiated)
        }
        .onChange(of: focus) { _, newFocus in
            if let newFocus { lastFocus = newFocus }
        }
    }

    private func entryFocus(in cards: SubviewsCollection) -> ShelfFocus? {
        switch lastFocus {
        case let .card(id) where cards.contains(where: { $0.id == id }):
            return lastFocus
        case .seeAll where seeAllAction != nil:
            return .seeAll
        default:
            return cards.first.map { .card($0.id) }
        }
    }
}
