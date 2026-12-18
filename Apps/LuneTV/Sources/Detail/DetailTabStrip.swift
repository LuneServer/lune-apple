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
    static let tabStripTopPadding: CGFloat = 56
    /// Where the hero's foot rests while focus is in the tabs: about a fifth of the way down the
    /// screen, so roughly a quarter of the hero (its artwork) stays in view above the strip and an
    /// episode preview still shows.
    static let tabsRestingPoint = UnitPoint(x: 0, y: 0.2)
    /// Minimum height of the tab panel: just enough for the page to scroll its tab strip up to the
    /// resting point (1080 − 20% − strip − gaps − foot padding) and no further. Taller, a short
    /// panel (one row of episodes) let the focus engine scroll the hero away and leave the lower
    /// half of the screen empty.
    static let panelMinHeight: CGFloat = 670
    /// Widest the hero copy column runs: no side poster, so the text never spans the whole screen.
    static let heroCopyMaxWidth: CGFloat = 1240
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
            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 14) {
                    ForEach(tabs) { tab in
                        tabButton(tab)
                    }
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
                GlassEffectContainer(spacing: 22) {
                    HStack(spacing: 22) {
                        ForEach(genres, id: \.self) { genre in
                            DiscoverGlassPillLink(kind: .genre, value: genre)
                        }
                        ForEach(studios, id: \.self) { studio in
                            DiscoverGlassPillLink(kind: .studio, value: studio, systemImage: "building.2")
                        }
                        ForEach(collections) { collection in
                            LuneGlassNavPill(
                                collection.name,
                                systemImage: LuneShellFormat.collectionsIcon,
                                value: AppDestination.collection(id: collection.id)
                            )
                        }
                    }
                    .padding(.horizontal, DetailPageMetrics.gutter)
                    .padding(.vertical, 14)
                }
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Page Scrolling

extension View {
    /// Scrolls a title page between its two resting positions as focus moves: the hero at the top
    /// while focus is in the hero; while focus is in the tabs, the hero scrolled up to a quarter of
    /// its height with the strip and its panel below. Focus inside a tab panel (untracked) leaves
    /// the page where it is.
    func detailPageScrolling(
        focus: DetailFocusTarget?,
        proxy: ScrollViewProxy,
        reduceMotion: Bool
    ) -> some View {
        onChange(of: focus) { _, newFocus in
            guard let newFocus else { return }
            withAnimation(reduceMotion ? nil : LuneMotion.settle) {
                if newFocus.isTab {
                    proxy.scrollTo(DetailScrollAnchor.tabs, anchor: DetailPageMetrics.tabsRestingPoint)
                } else {
                    proxy.scrollTo(DetailScrollAnchor.top, anchor: .top)
                }
            }
        }
    }
}
