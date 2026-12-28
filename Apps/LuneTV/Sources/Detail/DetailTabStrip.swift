import SwiftUI
import LuneKit
import LuneUI

// MARK: - Focus & Scroll Anchors

/// Focus targets on a title page. The action row's pills and the tab capsules are tracked so the
/// page can scroll between its two resting positions: the hero at the top (focus in the actions),
/// or the tab strip at the top with its panel below (focus in the tabs).
enum DetailFocusTarget: Hashable {
    case play
    case together
    case watchlist
    case more
    case tab(DetailTab)

    var isTab: Bool {
        if case .tab = self { return true }
        return false
    }
}

/// Scroll anchors of a title page: the top of the hero, and a zero-height marker at its foot
/// (`DetailTabsScrollMarker`), just above the tab strip.
enum DetailScrollAnchor: Hashable {
    case top
    case tabs
    /// The page's foot (`DetailPageEndMarker`), just below the tab panel.
    case end
}

/// The foot of a title page, right after its tab panel: while focus is in the tabs the page scrolls
/// this to the bottom of the screen, so the panel ends `panelFootMargin` above the screen's edge
/// and the hero fills the rest, rather than the panel riding up and leaving the screen half empty.
struct DetailPageEndMarker: View {
    var body: some View {
        Color.clear
            .frame(height: DetailPageMetrics.panelFootMargin)
            .id(DetailScrollAnchor.end)
            .accessibilityHidden(true)
    }
}

/// Zero-height marker between the hero and the tab strip, scrolled to while focus is in the tabs.
/// Being zero-height, its resting point is exact whatever the strip's height.
struct DetailTabsScrollMarker: View {
    var body: some View {
        Color.clear
            .frame(height: 0)
            .id(DetailScrollAnchor.tabs)
            .accessibilityHidden(true)
    }
}

/// Metrics shared by the tvOS title pages, so series, film and episode pages line up.
enum DetailPageMetrics {
    /// Leading / trailing inset of the hero copy, the tab strip and every panel.
    static let gutter: CGFloat = 80
    /// Height of the hero. The tab strip starts just above the fold, so it peeks on arrival.
    static let heroMinHeight: CGFloat = 840
    /// Room between the hero and the tab strip.
    static let tabStripTopPadding: CGFloat = 24
    /// While focus is in the tabs the page scrolls only as far as it needs to: the panel's foot
    /// rests this far above the bottom of the screen, and the hero's copy (title, synopsis, the
    /// focused episode's preview) stays in view above the strip.
    static let panelFootMargin: CGFloat = 36
    /// When the strip and its panel are too tall for that, the strip rests this far down the screen
    /// instead (a fixed 20% rest left one row of episodes over an empty lower half).
    static let tabsTopRestingPoint = UnitPoint(x: 0, y: 0.08)
    /// The tvOS screen, in points.
    static let screenHeight: CGFloat = 1080
    /// Widest the hero copy column runs, so the text never spans the whole screen.
    static let heroCopyMaxWidth: CGFloat = 1240
    /// Where the poster of a title with no backdrop stands, clear of the copy column.
    static let heroPoster = LuneHeroPicture.PosterPlacement(
        maxHeight: 560,
        insets: EdgeInsets(top: 180, leading: 0, bottom: 0, trailing: gutter)
    )
}

// MARK: - Tab Strip

/// A row of glass capsules where focus selects the tab: the same idiom as the player's Info /
/// Media Info tabs. One swipe down from the actions lands on the active tab (`.userInitiated`
/// default focus); the next swipe goes into its panel. An optional control sits at the right
/// (the season picker on a series).
struct DetailTabStrip<Trailing: View>: View {
    let tabs: [DetailTab]
    let current: DetailTab
    let focus: FocusState<DetailFocusTarget?>.Binding
    let onSelect: (DetailTab) -> Void
    @ViewBuilder let trailing: () -> Trailing

    init(
        tabs: [DetailTab],
        current: DetailTab,
        focus: FocusState<DetailFocusTarget?>.Binding,
        onSelect: @escaping (DetailTab) -> Void,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.tabs = tabs
        self.current = current
        self.focus = focus
        self.onSelect = onSelect
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            HStack(spacing: 14) {
                ForEach(tabs) { tab in
                    tabButton(tab)
                }
            }

            Spacer(minLength: 0)

            trailing()
        }
        .padding(.horizontal, DetailPageMetrics.gutter)
        .focusSection()
        // Entering the strip from the actions (or the panel) lands on the active tab rather than
        // the geometrically nearest one.
        .defaultFocus(focus, .tab(current), priority: .userInitiated)
    }

    private func tabButton(_ tab: DetailTab) -> some View {
        let isCurrent = tab == current
        let isFocused = focus.wrappedValue == .tab(tab)
        return Button {
            onSelect(tab)
        } label: {
            Text(tab.title)
                .font(LuneFont.cardTitle)
                .fontWeight(isCurrent ? .semibold : .medium)
                .foregroundStyle(
                    isFocused ? LuneColor.onAccent : (isCurrent ? LuneColor.ink : LuneColor.inkSecondary)
                )
                .padding(.horizontal, 30)
                .padding(.vertical, 14)
                // The glass family's chrome: white platter on focus (never tinted by the room behind),
                // and the active tab keeps a quiet tinted fill while focus is in its panel.
                .luneGlassControl(in: Capsule(), isFocused: isFocused, isSelected: isCurrent)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused(focus, equals: .tab(tab))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// MARK: - Details Facts

/// Label-over-value facts in three columns for the Details tab ("Director" / "Denis Villeneuve").
/// Labels are sentence case and quieter than their values.
struct DetailFactsGrid: View {
    let facts: [DetailFact]

    var body: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(minimum: 260), spacing: 56, alignment: .topLeading),
                count: 3
            ),
            alignment: .leading,
            spacing: 32
        ) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 6) {
                    Text(fact.label)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkMuted)
                    Text(fact.value)
                        .font(LuneFont.meta)
                        .foregroundStyle(LuneColor.ink)
                        .luneTabular()
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, DetailPageMetrics.gutter)
    }
}

/// Genre and studio pills (Discover) plus collection pills, in one horizontal row.
struct DetailLinkPillsRow: View {
    var genres: [String] = []
    var studios: [String] = []
    var collections: [CollectionSummaryDTO] = []

    var isEmpty: Bool {
        genres.isEmpty && studios.isEmpty && collections.isEmpty
    }

    var body: some View {
        if !isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(genres, id: \.self) { genre in
                        DiscoverChipLink(kind: .genre, value: genre)
                    }
                    ForEach(studios, id: \.self) { studio in
                        DiscoverChipLink(kind: .studio, value: studio, systemImage: "building.2")
                    }
                    ForEach(collections) { collection in
                        NavigationLink(value: AppDestination.collection(id: collection.id)) {
                            LuneSoftChipLabel(title: collection.name, systemImage: LuneShellFormat.collectionsIcon)
                        }
                        .buttonStyle(LuneNoPlatterButtonStyle())
                    }
                }
                .padding(.horizontal, DetailPageMetrics.gutter)
                .padding(.vertical, 14)
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Page Scrolling

extension View {
    /// Scrolls a title page between its two resting positions as focus moves: the hero at the top
    /// while focus is in the hero; while focus is in the tabs, just far enough that the panel ends
    /// near the bottom of the screen (`DetailPageEndMarker`), or, if the strip and panel are taller
    /// than the screen allows, the strip near the top. `sectionHeight` is the measured height of
    /// the strip and its panel; a tab whose panel is a different height re-settles the page. Focus
    /// inside a tab panel (untracked) leaves the page where it is.
    func detailPageScrolling(
        focus: DetailFocusTarget?,
        sectionHeight: CGFloat,
        proxy: ScrollViewProxy,
        reduceMotion: Bool
    ) -> some View {
        modifier(DetailPageScrollingModifier(
            focus: focus,
            sectionHeight: sectionHeight,
            proxy: proxy,
            reduceMotion: reduceMotion
        ))
    }
}

private struct DetailPageScrollingModifier: ViewModifier {
    let focus: DetailFocusTarget?
    let sectionHeight: CGFloat
    let proxy: ScrollViewProxy
    let reduceMotion: Bool

    private var availableRoom: CGFloat {
        DetailPageMetrics.screenHeight * (1 - DetailPageMetrics.tabsTopRestingPoint.y)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: focus) { oldFocus, newFocus in
                // Moving across tabs keeps the current scroll position unless the panel itself grows;
                // settling immediately here uses the outgoing tab's stale `sectionHeight`.
                if oldFocus?.isTab == true, newFocus?.isTab == true { return }
                settle(newFocus)
            }
            .onChange(of: sectionHeight) { oldHeight, newHeight in
                guard abs(newHeight - oldHeight) >= 1 else { return }
                guard focus?.isTab == true else { return }
                // When shrinking between two tabs that both fit on screen, the scroll view was
                // already pinned at `.end` and clamps to the new `.end` immediately; firing an
                // animated `scrollTo(.end)` on top of that clamp bounces the UIKit-backed More menu.
                let fitsBefore = oldHeight > 0 && oldHeight + DetailPageMetrics.panelFootMargin <= availableRoom
                let fitsAfter = newHeight > 0 && newHeight + DetailPageMetrics.panelFootMargin <= availableRoom
                if newHeight < oldHeight, fitsBefore, fitsAfter { return }
                settle(focus)
            }
    }

    private func settle(_ target: DetailFocusTarget?) {
        guard let target else { return }
        withAnimation(reduceMotion ? nil : LuneMotion.settle) {
            if target.isTab {
                if sectionHeight > 0, sectionHeight + DetailPageMetrics.panelFootMargin <= availableRoom {
                    proxy.scrollTo(DetailScrollAnchor.end, anchor: .bottom)
                } else {
                    proxy.scrollTo(DetailScrollAnchor.tabs, anchor: DetailPageMetrics.tabsTopRestingPoint)
                }
            } else {
                proxy.scrollTo(DetailScrollAnchor.top, anchor: .top)
            }
        }
    }
}
