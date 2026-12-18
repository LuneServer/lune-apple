import SwiftUI
import LuneKit

/// The items of a library's one Filters menu, shared by the tvOS filter bar and the iOS toolbar:
/// Sort, the anime All / Series / Films scope, content rating, year or decade, minimum score,
/// watched state and Favorites. Genre isn't here: it has its own chip row beside the menu.
struct LibraryFilterMenuContent: View {
    let libraryKind: String
    let facets: LibraryFacets
    let ratingSource: RatingSource
    @Binding var filter: LibraryFilterState
    /// iOS keeps the anime scope as a segmented control above the grid instead.
    var includesAnimeScope = true

    private var isAnime: Bool { libraryKind.lowercased() == "anime" }

    private var decades: [Int] {
        Array(Set(facets.years.map { ($0 / 10) * 10 })).sorted(by: >)
    }

    private var showDecades: Bool {
        facets.years.count > 6 && decades.count > 1
    }

    private var yearLabel: String {
        if let year = filter.year { return String(year) }
        if let decade = filter.decade { return "\(decade)s" }
        return "All"
    }

    var body: some View {
        Picker(selection: $filter.sort) {
            ForEach(LibrarySortOption.allCases, id: \.self) { option in
                Text(option.label).tag(option)
            }
        } label: {
            Label("Sort by", systemImage: "arrow.up.arrow.down")
            Text(filter.sort.label)
        }
        .pickerStyle(.menu)

        Section {
            if isAnime && includesAnimeScope {
                Picker(selection: $filter.animeScope) {
                    ForEach(AnimeScopeFilter.allCases, id: \.self) { scope in
                        Text(scope.label).tag(scope)
                    }
                } label: {
                    Label("Show", systemImage: "square.stack")
                    Text(filter.animeScope.label)
                }
                .pickerStyle(.menu)
            }

            if !facets.contentRatings.isEmpty {
                Picker(selection: $filter.contentRating) {
                    Text("All ratings").tag(String?.none)
                    ForEach(facets.contentRatings, id: \.self) { rating in
                        Text(rating).tag(Optional(rating))
                    }
                } label: {
                    Label("Content rating", systemImage: "shield")
                    Text(filter.contentRating ?? "All")
                }
                .pickerStyle(.menu)
            }

            if !facets.years.isEmpty {
                Menu {
                    checkButton("All years", isOn: filter.year == nil && filter.decade == nil) {
                        filter.year = nil
                        filter.decade = nil
                    }
                    if showDecades {
                        Section("Decades") {
                            ForEach(decades, id: \.self) { decade in
                                checkButton("\(decade)s", isOn: filter.decade == decade && filter.year == nil) {
                                    filter.decade = decade
                                    filter.year = nil
                                }
                            }
                        }
                    }
                    Section("Years") {
                        ForEach(facets.years, id: \.self) { year in
                            checkButton(String(year), isOn: filter.year == year) {
                                filter.year = year
                                filter.decade = nil
                            }
                        }
                    }
                } label: {
                    Label("Year", systemImage: "calendar")
                    Text(yearLabel)
                }
            }

            Picker(selection: $filter.minRating) {
                Text("Any score").tag(Int?.none)
                ForEach([7, 8, 9], id: \.self) { minimum in
                    Text(ratingSource.minimumScoreLabel(minimum)).tag(Optional(minimum))
                }
            } label: {
                Label("Minimum score", systemImage: "star")
                Text(filter.minRating.map(ratingSource.minimumScoreLabel) ?? "Any")
            }
            .pickerStyle(.menu)

            Picker(selection: $filter.watched) {
                ForEach(LibraryWatchedFilter.allCases, id: \.self) { option in
                    Text(Self.watchedLabel(option)).tag(option)
                }
            } label: {
                Label("Watched", systemImage: "eye")
                Text(Self.watchedLabel(filter.watched))
            }
            .pickerStyle(.menu)

            checkButton(
                "Favorites only",
                systemImage: filter.onlyFavorites ? "heart.fill" : "heart",
                isOn: filter.onlyFavorites
            ) {
                filter.onlyFavorites.toggle()
            }
        }

        // Clears only what this menu holds: the genre chip row is its own control.
        if filter.menuFilterCount(includesAnimeScope: includesAnimeScope) > 0 {
            Section {
                Button("Clear filters", systemImage: "xmark.circle") {
                    filter.resetMenuFilters(includesAnimeScope: includesAnimeScope)
                }
            }
        }
    }

    private static func watchedLabel(_ option: LibraryWatchedFilter) -> String {
        switch option {
        case .all: return "All"
        case .unwatched: return "Unwatched"
        case .watched: return "Watched"
        }
    }

    /// A menu row that shows a checkmark when on (Toggle rows don't render the same on tvOS).
    @ViewBuilder
    private func checkButton(
        _ title: String,
        systemImage: String? = nil,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            if isOn {
                Label(title, systemImage: "checkmark")
            } else if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
    }
}
