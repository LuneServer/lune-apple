import SwiftUI
import LuneKit
import LuneUI

/// The library's filter row, at the top of the wall's scroll content so it scrolls away with it.
/// At most three kinds of choice: Shuffle, one Filters menu (sort, rating, year, score, watched,
/// favorites and the anime scope) and the genre chips. Genres come last because the row can run
/// past the screen edge; Shuffle and Filters stay put at the left.
struct LibraryFilterBar: View {
    let libraryKind: String
    let facets: LibraryFacets
    let ratingSource: RatingSource
    @Binding var state: LibraryFilterState
    /// The A–Z strip stands at the right: the row fades out before it.
    var endsBeforeLetters: Bool = false
    var canShuffle: Bool = false
    var onShuffle: () -> Void = {}

    @FocusState private var isShuffleFocused: Bool

    private var filtersTitle: String {
        let count = state.menuFilterCount
        return count > 0 ? "Filters · \(count)" : "Filters"
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                LuneGlassMenu(
                    filtersTitle,
                    systemImage: "line.3.horizontal.decrease",
                    isActive: state.menuFilterCount > 0
                ) {
                    LibraryFilterMenuContent(
                        libraryKind: libraryKind,
                        facets: facets,
                        ratingSource: ratingSource,
                        filter: $state
                    )
                }

                // After Filters, so arriving in a library never lands on a random-title action.
                Button(action: onShuffle) {
                    LuneGlassMenuLabel("Shuffle", systemImage: "shuffle", isFocused: isShuffleFocused)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .luneGlassControl(in: Capsule(), isFocused: isShuffleFocused)
                }
                .buttonStyle(LuneNoPlatterButtonStyle())
                .focused($isShuffleFocused)
                .disabled(!canShuffle)

                if !facets.genres.isEmpty {
                    Capsule()
                        .fill(LuneColor.tone.opacity(0.18))
                        .frame(width: 2, height: 32)
                        .padding(.horizontal, 6)
                        .accessibilityHidden(true)

                    LibraryGenreChips(genres: facets.genres, selection: $state.genre)
                }
            }
            .padding(.horizontal, LuneSpacing.tabRootGridInset) // aligned with the poster grid
            .padding(.vertical, 14)
        }
        .scrollClipDisabled()
        .padding(.trailing, endsBeforeLetters ? LuneSpacing.tabRootGridInset : 0)
        .mask {
            // Open on every other side, for a focused pill's lift and pills scrolled off to the left.
            HStack(spacing: 0) {
                Color.black
                if endsBeforeLetters {
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: LuneSpacing.tabRootGridInset)
                    Color.clear.frame(width: LuneSpacing.tabRootGridInset)
                }
            }
            .padding(.vertical, -40)
            .padding(.leading, -200)
            .padding(.trailing, endsBeforeLetters ? 0 : -200)
        }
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
