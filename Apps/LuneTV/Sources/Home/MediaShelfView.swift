import SwiftUI
import LuneUI

/// Reusable `.focusSection()` horizontal media shelf with `LuneFont.sectionTitle` header,
/// optional `"See all"` Liquid Glass pill, and smooth `LazyHStack` scrolling.
struct MediaShelfView<Content: View>: View {
    let title: String
    let subtitle: String?
    let seeAllAction: (() -> Void)?
    let itemSpacing: CGFloat
    let headerSpacing: CGFloat
    let rowVerticalPadding: CGFloat
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        subtitle: String? = nil,
        itemSpacing: CGFloat = 38,
        headerSpacing: CGFloat = 24,
        rowVerticalPadding: CGFloat = 18,
        seeAllAction: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.itemSpacing = itemSpacing
        self.headerSpacing = headerSpacing
        self.rowVerticalPadding = rowVerticalPadding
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

                if let seeAllAction {
                    LuneSecondaryGlassButton("See all", systemImage: "chevron.right") {
                        seeAllAction()
                    }
                }
            }
            .padding(.horizontal, 80)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: itemSpacing) {
                    content()
                }
                .padding(.horizontal, 80)
                .padding(.vertical, rowVerticalPadding)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}
