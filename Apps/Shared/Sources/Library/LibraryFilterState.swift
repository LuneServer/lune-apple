import Foundation

/// Library browse sort / filter state shared by the tvOS filter bar and the iOS filter menu.
enum LibrarySortOption: String, CaseIterable, Sendable, Hashable {
    case title = "title"
    case recent = "recent"
    case year = "year"
    case rating = "rating"

    var label: String {
        switch self {
        case .title: return "Title A–Z"
        case .recent: return "Recently added"
        case .year: return "Year"
        case .rating: return "Rating"
        }
    }
}

enum LibraryWatchedFilter: String, CaseIterable, Sendable, Hashable {
    case all = ""
    case unwatched = "unwatched"
    case watched = "watched"

    var label: String {
        switch self {
        case .all: return "Watched"
        case .unwatched: return "Unwatched"
        case .watched: return "Watched only"
        }
    }
}

enum AnimeScopeFilter: String, CaseIterable, Sendable, Hashable {
    case all
    case series
    case films

    var label: String {
        switch self {
        case .all: return "All"
        case .series: return "Series"
        case .films: return "Films"
        }
    }
}

struct LibraryFilterState: Sendable, Hashable {
    var sort: LibrarySortOption = .title
    var genre: String?
    var contentRating: String?
    var year: Int?
    var decade: Int?
    /// Minimum score (0–10) from the user's primary rating source.
    var minRating: Int?
    var watched: LibraryWatchedFilter = .all
    var onlyFavorites: Bool = false
    var animeScope: AnimeScopeFilter = .all

    var hasActiveFilters: Bool {
        genre != nil
            || contentRating != nil
            || year != nil
            || decade != nil
            || minRating != nil
            || watched != .all
            || onlyFavorites
            || animeScope != .all
    }

    /// How many filters are set inside the Filters menu: everything except the genre, which has
    /// its own chip row, and the sort, which only orders the wall. Pass `includesAnimeScope: false`
    /// where the anime scope has its own control instead of a menu row (iOS).
    func menuFilterCount(includesAnimeScope: Bool) -> Int {
        [
            contentRating != nil,
            year != nil || decade != nil,
            minRating != nil,
            watched != .all,
            onlyFavorites,
            includesAnimeScope && animeScope != .all,
        ].filter { $0 }.count
    }

    /// `menuFilterCount(includesAnimeScope: true)`: the tvOS menu, which holds the anime scope.
    var menuFilterCount: Int { menuFilterCount(includesAnimeScope: true) }

    /// Clears what the Filters menu controls, leaving the genre chip (and, where it has its own
    /// control, the anime scope) as they are.
    mutating func resetMenuFilters(includesAnimeScope: Bool) {
        contentRating = nil
        year = nil
        decade = nil
        minRating = nil
        watched = .all
        onlyFavorites = false
        if includesAnimeScope { animeScope = .all }
    }

    mutating func resetFilters() {
        genre = nil
        contentRating = nil
        year = nil
        decade = nil
        minRating = nil
        watched = .all
        onlyFavorites = false
        animeScope = .all
    }
}

/// What a search page last searched for; `attempt` makes Try again search for the same words.
struct SearchKey: Equatable {
    let term: String
    let attempt: Int
}
