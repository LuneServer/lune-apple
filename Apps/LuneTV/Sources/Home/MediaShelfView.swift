import SwiftUI
import LuneUI

/// Reusable `.focusSection()` horizontal media shelf with `LuneFont.sectionTitle` header,
/// optional `"See All"` Liquid Glass pill, and smooth `LazyHStack` scrolling.
struct MediaShelfView<Content: View>: View {
    let title: String
    let subtitle: String?
    let seeAllAction: (() -> Void)?
    let itemSpacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        subtitle: String? = nil,
        itemSpacing: CGFloat = 38,
        seeAllAction: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.itemSpacing = itemSpacing
        self.seeAllAction = seeAllAction
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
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
                    LuneSecondaryGlassButton("See All", systemImage: "chevron.right") {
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
                .padding(.vertical, 18)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}
