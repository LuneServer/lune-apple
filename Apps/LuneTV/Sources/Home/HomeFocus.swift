import SwiftUI
import LuneKit
import LuneUI

/// Where focus is on Home, and which up-next card the hero shows because of it.
@MainActor
@Observable
final class HomeFocus {
    /// Up-next card that currently holds focus (updates on every focus move).
    fileprivate(set) var card: String?
    /// The same, for the first shelf while the hero is pinned above it.
    var pinnedCard: String?
    /// Up-next card the hero is featuring. Follows `card` after a short debounce and stays put when
    /// focus leaves the row, so Resume plays what was last hovered.
    fileprivate(set) var featuredCard: String?
    /// Whether any button in the hero holds focus.
    fileprivate(set) var isHeroFocused = false
    var isScrolledPastTop = false
    /// The hero backdrop actually on screen (reported as it starts to fade in), which lights the
    /// room: following the hero's path instead lit the room before the picture had loaded.
    fileprivate(set) var shownBackdrop: String?

    static func key(_ entry: HomeUpNextItem) -> String {
        "\(entry.isNextUp ? "next" : "resume"):\(entry.item.id)"
    }

    func cardFocusChanged(_ key: String, _ isFocused: Bool, isPinnedToHero: Bool) {
        if isFocused {
            card = key
        } else if card == key {
            // Focus left the row (e.g. up to the hero) before the debounce fired: clearing the key
            // cancels the pending swap, so the hero never cross-fades under the viewer as focus
            // lands on its buttons.
            card = nil
        }
        guard isPinnedToHero else { return }
        if isFocused {
            pinnedCard = key
        } else if pinnedCard == key {
            pinnedCard = nil
        }
    }

    /// The up-next entry the hero shows: the last one focus rested on, else the first.
    fileprivate func featured(in candidates: [HomeUpNextItem]) -> HomeUpNextItem? {
        candidates.first { Self.key($0) == featuredCard } ?? candidates.first
    }
}

/// The hero, following focus along the up-next row without redrawing the rows.
struct HomeHero: View {
    let focus: HomeFocus
    let candidates: [HomeUpNextItem]
    /// Shown when nothing is in progress.
    let fallback: HeroBannerContent?
    let primaryFocus: FocusState<Bool>.Binding
    let makeContent: (HomeUpNextItem) -> HeroBannerContent
    let onPrimaryAction: (HeroBannerContent) -> Void
    let onDetailsAction: (HeroBannerContent) -> Void

    var body: some View {
        if let content = focus.featured(in: candidates).map(makeContent) ?? fallback {
            HeroBannerView(
                content: content,
                primaryFocus: primaryFocus,
                onFocusChange: { focus.isHeroFocused = $0 },
                onBackdropShown: { focus.shownBackdrop = $0 },
                onPrimaryAction: { onPrimaryAction(content) },
                onDetailsAction: { onDetailsAction(content) }
            )
        }
    }
}

/// Lights the room from the hero's picture as it appears (so the room changes with it), or from a
/// focused card in the shelves below. The up-next rows change the hero, so their cards don't light
/// it directly; the hero's next picture is rendered ahead, from the moment focus lands on its card.
struct HomeRoomSource: ViewModifier {
    let focus: HomeFocus
    let candidates: [HomeUpNextItem]
    let fallbackBackdrop: String?

    func body(content: Content) -> some View {
        content.luneAmbientSource(roomPath, upcoming: upcoming, followsFocus: true, immediate: true)
    }

    private var heroBackdrop: String? {
        guard let entry = focus.featured(in: candidates) else { return fallbackBackdrop }
        return Self.backdrop(entry)
    }

    /// The backdrop on screen once it has appeared, so the room never runs ahead of the picture;
    /// nothing when the hero has no backdrop.
    private var roomPath: String? {
        guard let path = heroBackdrop, !path.isEmpty else { return nil }
        return focus.shownBackdrop ?? path
    }

    /// The picture the hero is about to show: the focused card's as soon as focus lands, before the
    /// hero's debounce, so the room has it rendered by the time the hero swaps.
    private var upcoming: String? {
        guard let card = focus.card, let entry = candidates.first(where: { HomeFocus.key($0) == card }) else {
            return heroBackdrop
        }
        return Self.backdrop(entry)
    }

    private static func backdrop(_ entry: HomeUpNextItem) -> String? {
        entry.item.backdropURL ?? entry.item.posterURL
    }
}

/// Acts on where focus goes: moves the hero on once it rests on a card, and brings the top of the
/// page back when it returns there.
struct HomeFocusFollower: View {
    let focus: HomeFocus
    let pinsFirstShelf: Bool
    let scrollToTop: () -> Void

    private struct PinKey: Equatable {
        let isTopFocused: Bool
        let isScrolledPastTop: Bool

        var needsScroll: Bool { isTopFocused && isScrolledPastTop }
    }

    /// Focus is in the hero or the shelf pinned below it.
    private var pinKey: PinKey {
        PinKey(
            isTopFocused: focus.isHeroFocused || (pinsFirstShelf && focus.pinnedCard != nil),
            isScrolledPastTop: focus.isScrolledPastTop
        )
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: pinKey) {
                guard pinKey.needsScroll else { return }
                // Brief settle window so focus moving downward off Continue Watching cancels this
                // before it fires, while returning upward from lower shelves (or any focus-engine
                // nudge) glides cleanly back to offset 0.
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, pinKey.needsScroll else { return }
                scrollToTop()
            }
            .task(id: focus.card) {
                // Debounce so sweeping across the row doesn't thrash the hero backdrop.
                guard let key = focus.card, key != focus.featuredCard else { return }
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                // No withAnimation: the hero text switches instantly, and only the backdrop
                // cross-fades (LuneArtworkImage animates its own swap). Animating the whole hero
                // double-exposed both titles, and if focus moved up mid-fade the viewer landed on a
                // ghosted, still-changing hero.
                focus.featuredCard = key
            }
    }
}
