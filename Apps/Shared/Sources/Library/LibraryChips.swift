import SwiftUI
import LuneUI

/// A library's genre chips: "All" then each genre facet. The active chip is solid silver (ink fill,
/// canvas-dark text); on tvOS the focused chip turns white, as every focused control does.
/// Lay it out inside a horizontal `ScrollView` (tvOS shares the row with Shuffle and Filters).
struct LibraryGenreChips: View {
    let genres: [String]
    @Binding var selection: String?

    var body: some View {
        LibraryGenreChip(title: "All", isActive: selection == nil) {
            selection = nil
        }
        ForEach(genres, id: \.self) { genre in
            LibraryGenreChip(title: genre, isActive: selection == genre) {
                selection = selection == genre ? nil : genre
            }
        }
    }
}

struct LibraryGenreChip: View {
    let title: String
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LuneSoftChipLabel(title: title, isActive: isActive)
        }
        #if os(tvOS)
        .buttonStyle(LuneNoPlatterButtonStyle())
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// The soft chip: a quiet tonal pill on the canvas (never glass: glass is for controls over
/// pictures), white under focus on tvOS. The library genre chips and the title page's genre,
/// studio and collection links share it.
struct LuneSoftChipLabel: View {
    let title: String
    var systemImage: String? = nil
    var isActive: Bool = false

    @Environment(\.isFocused) private var isFocused

    #if os(tvOS)
    // Matches the Shuffle and Filters glass pills beside it (`LuneGlassMenuLabel`).
    private static let font = Font.system(size: 20, weight: .medium)
    private static let horizontalPadding: CGFloat = 24
    private static let verticalPadding: CGFloat = 12
    #else
    private static let font = Font.subheadline.weight(.medium)
    private static let horizontalPadding: CGFloat = 14
    private static let verticalPadding: CGFloat = 7
    #endif

    private var fill: Color {
        if isFocused { return LuneColor.accent }
        #if os(tvOS)
        // On TV white means focus, so the chosen chip is a quiet tinted fill (like a chosen tab),
        // never the solid silver that reads as focused.
        return isActive ? LuneColor.tone.opacity(0.24) : LuneColor.tone.opacity(0.1)
        #else
        return isActive ? LuneColor.ink : LuneColor.tone.opacity(0.1)
        #endif
    }

    private var foreground: Color {
        if isFocused { return LuneColor.onAccent }
        #if os(tvOS)
        return isActive ? LuneColor.inkStrong : LuneColor.ink
        #else
        return isActive ? LuneColor.onInkStrong : LuneColor.ink
        #endif
    }

    var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
            .font(Self.font)
            .fontWeight(isActive ? .semibold : nil)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, Self.verticalPadding)
            .background(Capsule().fill(fill))
            .overlay(
                Capsule().strokeBorder(
                    LuneColor.tone.opacity(isFocused || isActive ? 0 : 0.16),
                    lineWidth: 1
                )
            )
            .contentShape(Capsule())
            #if !os(tvOS)
            // Drawn about 34pt tall; tappable across the 44pt minimum.
            .luneHitTarget(drawnHeight: 34)
            #endif
            .scaleEffect(isFocused ? 1.04 : 1)
            .animation(LuneMotion.ui, value: isFocused)
            .animation(LuneMotion.ui, value: isActive)
    }
}

/// A quiet content-rating label (`PG-13`, `TV-MA`) for the library preview: the shared `LuneChip`
/// (a quiet tinted label, not glass: static facts aren't controls).
struct LibraryContentRatingChip: View {
    let text: String

    var body: some View {
        LuneChip(text)
            .accessibilityLabel("Rated \(text)")
    }
}
