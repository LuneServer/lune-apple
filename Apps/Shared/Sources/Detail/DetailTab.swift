import Foundation

/// The tabbed panel under a title page's hero (lune-brand Detail archetype: "one big picture, tabs
/// below"). One panel shows at a time instead of a long stack of shelves; a tab with nothing in it
/// is left out rather than shown empty.
///
/// tvOS draws these as a row of glass capsules where focus selects the tab (the player's Info /
/// Media Info idiom); iOS draws them as a segmented control.
enum DetailTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case episodes
    case chapters
    case cast
    case similar
    case details

    var id: String { rawValue }

    /// Sentence-case tab label.
    var title: String {
        switch self {
        case .episodes: return "Episodes"
        case .chapters: return "Chapters"
        case .cast: return "Cast & crew"
        case .similar: return "More like this"
        case .details: return "Details"
        }
    }

    /// The tabs that have content, in display order.
    static func available(
        episodes: Bool = false,
        chapters: Bool = false,
        cast: Bool = false,
        similar: Bool = false,
        details: Bool = false
    ) -> [DetailTab] {
        var tabs: [DetailTab] = []
        if episodes { tabs.append(.episodes) }
        if chapters { tabs.append(.chapters) }
        if cast { tabs.append(.cast) }
        if similar { tabs.append(.similar) }
        if details { tabs.append(.details) }
        return tabs
    }

    /// The tab to show: the selection when it is still available, else the first tab. A page whose
    /// tabs change under it (an episode page swapping to the next episode, a late "More like this")
    /// never ends up on a tab that no longer exists.
    static func resolved(_ selection: DetailTab?, in tabs: [DetailTab]) -> DetailTab? {
        if let selection, tabs.contains(selection) { return selection }
        return tabs.first
    }
}
