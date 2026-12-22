import SwiftUI
import UIKit
import LuneKit
import LuneUI

/// How a synced `SubtitleStyle` draws on Apple TV. Shared by `SubtitleOverlayView` (native
/// player) and `AetherSubtitleOverlayView`, so both engines read the same. Bitmap subtitles
/// (PGS / DVB / DVD) are images and are not restyled.
extension SubtitleStyle {
    /// Multiplier on the 40 pt base cue size (lune-web uses roughly the same ratios).
    var fontScale: CGFloat {
        switch size {
        case .small: return 0.8
        case .medium: return 1.0
        case .large: return 1.25
        }
    }

    /// Text colour. White stays Pure White (`LuneColor.accent`), exactly the original look; the
    /// others use lune-web's swatches so both clients match.
    var textColor: SwiftUI.Color {
        Self.swiftUIColor(color)
    }

    static func swiftUIColor(_ color: SubtitleStyle.Color) -> SwiftUI.Color {
        switch color {
        case .white: return LuneColor.accent
        case .yellow: return rgb(0xFF, 0xE0, 0x66)
        case .cyan: return rgb(0x6E, 0xE7, 0xFF)
        case .green: return rgb(0x86, 0xEF, 0xAC)
        case .magenta: return rgb(0xF9, 0xA8, 0xD4)
        }
    }

    private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> SwiftUI.Color {
        SwiftUI.Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }
}

extension View {
    /// Outline (when on) plus the soft drop shadow every cue keeps for depth (`shadowOpacity` is
    /// each overlay's original value). Apply to the `Text` before its background so the box
    /// itself never casts the outline.
    func subtitleGlyphEffects(_ style: SubtitleStyle, shadowOpacity: Double) -> some View {
        modifier(SubtitleGlyphEffects(style: style, shadowOpacity: shadowOpacity))
    }

    /// The dark translucent cue box, drawn only when the style has its background on.
    func subtitleBox(_ style: SubtitleStyle, opacity: Double) -> some View {
        background {
            if style.background {
                RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous)
                    .fill(Color.black.opacity(opacity))
            }
        }
    }
}

private struct SubtitleGlyphEffects: ViewModifier {
    let style: SubtitleStyle
    let shadowOpacity: Double

    func body(content: Content) -> some View {
        if style.outline {
            // A hairline stroke from four hard shadows; each one also shadows the ones before it,
            // which fills in the diagonals. Scales with the cue size like lune-web's em-based stroke.
            let w = 1.8 * style.fontScale
            content
                .shadow(color: .black.opacity(0.95), radius: 0, x: w, y: 0)
                .shadow(color: .black.opacity(0.95), radius: 0, x: -w, y: 0)
                .shadow(color: .black.opacity(0.95), radius: 0, x: 0, y: w)
                .shadow(color: .black.opacity(0.95), radius: 0, x: 0, y: -w)
                .shadow(color: .black.opacity(shadowOpacity), radius: 4, x: 0, y: 2)
        } else {
            content.shadow(color: .black.opacity(shadowOpacity), radius: 4, x: 0, y: 2)
        }
    }
}

// MARK: - Player Menu & Saving

/// The "Subtitle Style" submenu both players add to their Subtitles menu: Size and Colour pickers
/// plus Background / Outline toggles. Selecting applies at once and saves to the user's synced
/// preferences through `onSelect`.
@MainActor
func subtitleStyleMenu(current: SubtitleStyle, onSelect: @escaping @MainActor (SubtitleStyle) -> Void) -> UIMenu {
    func pick(_ title: String, selected: Bool, _ change: @escaping (inout SubtitleStyle) -> Void) -> UIAction {
        UIAction(title: title, state: selected ? .on : .off) { _ in
            var next = current
            change(&next)
            Task { @MainActor in onSelect(next) }
        }
    }
    let sizes = SubtitleStyle.Size.allCases.map { size in
        pick(size.displayName, selected: current.size == size) { $0.size = size }
    }
    let colors = SubtitleStyle.Color.allCases.map { color in
        pick(color.displayName, selected: current.color == color) { $0.color = color }
    }
    return UIMenu(
        title: "Subtitle style",
        image: UIImage(systemName: "textformat.size"),
        children: [
            UIMenu(title: "Size", subtitle: current.size.displayName, children: sizes),
            UIMenu(title: "Colour", subtitle: current.color.displayName, children: colors),
            pick("Background", selected: current.background) { $0.background.toggle() },
            pick("Outline", selected: current.outline) { $0.outline.toggle() },
        ]
    )
}

extension AuthSession {
    /// Saves a subtitle style picked in the player into the synced preferences.
    func saveSubtitleStyle(_ style: SubtitleStyle) async {
        guard let current = currentPreferences, current.subtitleStyle != style else { return }
        var edited = current
        edited.subtitleStyle = style
        // On failure the player keeps showing the picked style for this session and the next
        // pick (or a Settings change) saves it again.
        try? await changePreferences(from: current, to: edited)
    }
}
