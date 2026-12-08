import SwiftUI
import LuneKit
import LuneUI

/// Scrollable Liquid Glass filter bar rendered at the top of Library browse scroll content
/// so it scrolls away cleanly as the user browses down through the grid.
struct LibraryFilterBar: View {
    let libraryKind: String
    let facets: LibraryFacets
    let ratingSource: RatingSource
    @Binding var state: LibraryFilterState

    private var isAnime: Bool {
        libraryKind.lowercased() == "anime"
    }

    private var decades: [Int] {
        Array(Set(facets.years.map { ($0 / 10) * 10 })).sorted(by: >)
    }

    private var showDecades: Bool {
        facets.years.count > 6 && decades.count > 1
    }

    private var yearLabel: String {
        if let year = state.year {
            return String(year)
        }
        if let decade = state.decade {
            return "\(decade)s"
        }
        return "Year"
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                // Sort picker
                FilterMenuPill(
                    title: state.sort.label,
                    dialogTitle: "Sort By",
                    systemImage: "arrow.up.arrow.down",
                    isActive: false
                ) {
                    ForEach(LibrarySortOption.allCases, id: \.self) { option in
                        Button {
                            state.sort = option
                        } label: {
                            if state.sort == option {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                }

                // Anime All | Series | Films pills
                if isAnime {
                    ForEach(AnimeScopeFilter.allCases, id: \.self) { scope in
                        LuneSecondaryGlassButton(
                            scope.label,
                            isActive: state.animeScope == scope && scope != .all
                        ) {
                            state.animeScope = scope
                        }
                    }
                }

                // Genre picker
                if !facets.genres.isEmpty {
                    FilterMenuPill(
                        title: state.genre ?? "Genre",
                        dialogTitle: "Genre",
                        systemImage: "tag",
                        isActive: state.genre != nil
                    ) {
                        Button("All Genres") { state.genre = nil }
                        ForEach(facets.genres, id: \.self) { genre in
                            Button {
                                state.genre = genre
                            } label: {
                                if state.genre == genre {
                                    Label(genre, systemImage: "checkmark")
                                } else {
                                    Text(genre)
                                }
                            }
                        }
                    }
                }

                // Content Rating picker
                if !facets.contentRatings.isEmpty {
                    FilterMenuPill(
                        title: state.contentRating ?? "Rating",
                        dialogTitle: "Content Rating",
                        systemImage: "shield",
                        isActive: state.contentRating != nil
                    ) {
                        Button("All Ratings") { state.contentRating = nil }
                        ForEach(facets.contentRatings, id: \.self) { rating in
                            Button {
                                state.contentRating = rating
                            } label: {
                                if state.contentRating == rating {
                                    Label(rating, systemImage: "checkmark")
                                } else {
                                    Text(rating)
                                }
                            }
                        }
                    }
                }

                // Year / Decade picker
                if !facets.years.isEmpty {
                    FilterMenuPill(
                        title: yearLabel,
                        dialogTitle: "Year",
                        systemImage: "calendar",
                        isActive: state.year != nil || state.decade != nil
                    ) {
                        Button("All Years") {
                            state.year = nil
                            state.decade = nil
                        }
                        if showDecades {
                            ForEach(decades, id: \.self) { decade in
                                Button {
                                    state.decade = decade
                                    state.year = nil
                                } label: {
                                    let label = "\(decade)s"
                                    if state.decade == decade && state.year == nil {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                        }
                        ForEach(facets.years, id: \.self) { year in
                            Button {
                                state.year = year
                                state.decade = nil
                            } label: {
                                if state.year == year {
                                    Label(String(year), systemImage: "checkmark")
                                } else {
                                    Text(String(year))
                                }
                            }
                        }
                    }
                }

                // Minimum score picker (the user's primary rating source)
                FilterMenuPill(
                    title: state.minRating.map(ratingSource.minimumScoreLabel) ?? "Score",
                    dialogTitle: "Minimum Score",
                    systemImage: "star",
                    isActive: state.minRating != nil
                ) {
                    Button("Any Score") { state.minRating = nil }
                    ForEach([7, 8, 9], id: \.self) { minimum in
                        Button {
                            state.minRating = minimum
                        } label: {
                            if state.minRating == minimum {
                                Label(ratingSource.minimumScoreLabel(minimum), systemImage: "checkmark")
                            } else {
                                Text(ratingSource.minimumScoreLabel(minimum))
                            }
                        }
                    }
                }

                // Watched Status picker
                FilterMenuPill(
                    title: state.watched.label,
                    dialogTitle: "Watched Status",
                    systemImage: "eye",
                    isActive: state.watched != .all
                ) {
                    ForEach(LibraryWatchedFilter.allCases, id: \.self) { option in
                        Button {
                            state.watched = option
                        } label: {
                            let label = option == .all ? "All" : option.label
                            if state.watched == option {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                }

                // Favorites quick toggle
                LuneSecondaryGlassButton(
                    "Favorites",
                    systemImage: state.onlyFavorites ? "heart.fill" : "heart",
                    isActive: state.onlyFavorites
                ) {
                    state.onlyFavorites.toggle()
                }

                if state.hasActiveFilters {
                    LuneSecondaryGlassButton("Clear", systemImage: "xmark") {
                        state.resetFilters()
                    }
                }
            }
            .padding(.horizontal, LuneSpacing.tabRootGridInset) // aligned with the poster grid
            .padding(.vertical, 14)
        }
        .scrollClipDisabled()
        .focusSection()
    }
}

/// Focus-adaptive Liquid Glass picker pill backed by `LuneSecondaryGlassButton` + `.confirmationDialog`
/// so horizontal tvOS focus traversal across all filter bar items stays completely uniform.
struct FilterMenuPill<MenuContent: View>: View {
    let title: String
    let dialogTitle: String
    let systemImage: String
    let isActive: Bool
    @ViewBuilder let menuContent: () -> MenuContent

    @State private var isPresented = false

    init(
        title: String,
        dialogTitle: String,
        systemImage: String,
        isActive: Bool,
        @ViewBuilder menuContent: @escaping () -> MenuContent
    ) {
        self.title = title
        self.dialogTitle = dialogTitle
        self.systemImage = systemImage
        self.isActive = isActive
        self.menuContent = menuContent
    }

    var body: some View {
        LuneSecondaryGlassButton(
            title,
            systemImage: systemImage,
            isActive: isActive
        ) {
            isPresented = true
        }
        .confirmationDialog(
            dialogTitle,
            isPresented: $isPresented,
            titleVisibility: .visible
        ) {
            menuContent()
            Button("Cancel", role: .cancel) {}
        }
    }
}
