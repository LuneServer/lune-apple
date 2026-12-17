import SwiftUI
import LuneUI

/// The transport row's Watch Together button, "Together · 3", drawn like the row's other
/// secondary capsules (`LuneSecondaryGlassButton` at the transport's 60 pt height).
///
/// While the room is live (it has left the lobby) the people glyph gives way to a Lunar Blue dot
/// beside the words: The Live Blue Rule (blue marks live activity only) and The Dot Plus Words
/// Rule (the dot never stands alone). On the white focus platter the dot takes the light theme's
/// deeper blue, which holds its contrast on white.
struct PlayerTogetherButton: View {
    let memberCount: Int
    let isLive: Bool
    /// The Together panel is open.
    let isActive: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    private static let dotSize: CGFloat = 14

    private var title: String { "Together · \(memberCount)" }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if isLive {
                    Circle()
                        .fill(LuneColor.telemetry)
                        .frame(width: Self.dotSize, height: Self.dotSize)
                        .environment(\.colorScheme, isFocused ? .light : .dark)
                } else {
                    Image(systemName: "person.2.fill")
                }
                Text(title)
            }
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(isFocused ? LuneColor.onAccent : LuneColor.ink)
            .luneTabular()
            .padding(.horizontal, 26)
            .frame(minHeight: 60)
            .background(
                Capsule().fill(
                    isFocused
                        ? Color.white
                        : (isActive ? LuneColor.tone.opacity(0.32) : LuneColor.tone.opacity(0.12))
                )
            )
            .overlay(
                Capsule().strokeBorder(
                    isFocused
                        ? Color.clear
                        : (isActive ? LuneColor.tone.opacity(0.6) : LuneColor.tone.opacity(0.18)),
                    lineWidth: 1
                )
            )
            .scaleEffect(isFocused ? 1.04 : 1.0)
            .animation(LuneMotion.ui, value: isFocused)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
        .accessibilityLabel(isLive ? "Watch Together, live, \(memberCount) in the room" : "Watch Together, \(memberCount) in the room")
    }
}
