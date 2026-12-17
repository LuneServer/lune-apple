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
            LibraryGenreChipLabel(title: title, isActive: isActive)
        }
        #if os(tvOS)
        .buttonStyle(LuneNoPlatterButtonStyle())
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct LibraryGenreChipLabel: View {
    let title: String
    let isActive: Bool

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
        return isActive ? LuneColor.ink : LuneColor.tone.opacity(0.1)
    }

    private var foreground: Color {
        if isFocused { return LuneColor.onAccent }
        return isActive ? LuneColor.onInkStrong : LuneColor.ink
    }

    var body: some View {
        Text(title)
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
            .scaleEffect(isFocused ? 1.04 : 1)
            .animation(LuneMotion.ui, value: isFocused)
            .animation(LuneMotion.ui, value: isActive)
    }
}

/// A quiet content-rating label (`PG-13`, `TV-MA`) for the library preview: a hairline outline on
/// the canvas, not glass (static facts aren't controls).
struct LibraryContentRatingChip: View {
    let text: String

    #if os(tvOS)
    private static let insets = EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10)
    private static let lineWidth: CGFloat = 1.5
    #else
    private static let insets = EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6)
    private static let lineWidth: CGFloat = 1
    #endif

    var body: some View {
        Text(text)
            .font(LuneFont.pill)
            .tracking(LuneFont.Tracking.pill)
            .foregroundStyle(LuneColor.ink)
            .luneTabular()
            .lineLimit(1)
            .padding(Self.insets)
            .overlay(
                RoundedRectangle(cornerRadius: LuneRadius.chip, style: .continuous)
                    .strokeBorder(LuneColor.tone.opacity(0.3), lineWidth: Self.lineWidth)
            )
            .accessibilityLabel("Rated \(text)")
    }
}
