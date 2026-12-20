import SwiftUI

/// Circular Cast & Crew portrait card (`180×180pt` default) with lazy artwork,
/// monogram fallback, and external name + character role that brightens on focus.
public struct LunePersonPortrait: View {
    public let name: String
    public let role: String?
    public let artworkPath: String?
    public let size: CGFloat
    public let action: () -> Void

    @FocusState private var isFocused: Bool

    public init(
        name: String,
        role: String? = nil,
        artworkPath: String?,
        size: CGFloat = 180,
        action: @escaping () -> Void
    ) {
        self.name = name
        self.role = role
        self.artworkPath = artworkPath
        self.size = size
        self.action = action
    }

    private var monogram: String {
        let parts = name
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .compactMap(\.first)
            .map { String($0).uppercased() }
        return parts.isEmpty ? "?" : parts.joined()
    }

    public var body: some View {
        VStack(spacing: 24) {
            portraitButton

            VStack(spacing: 3) {
                Text(name)
                    .font(LuneFont.cardTitle)
                    .tracking(LuneFont.Tracking.cardTitle)
                    .foregroundStyle(isFocused ? LuneColor.inkStrong : LuneColor.ink)
                    .lineLimit(1)

                if let role, !role.isEmpty {
                    Text(role)
                        .font(LuneFont.cardSubtitle)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .opacity(isFocused ? 1.0 : 0.65)
                        .lineLimit(1)
                }
            }
            .padding(.top, 4)
            .frame(width: max(196, size + 16))
            .multilineTextAlignment(.center)
            .animation(.easeOut(duration: 0.18), value: isFocused)
        }
    }

    @ViewBuilder
    private var portraitButton: some View {
        let button = Button(action: action) {
            LuneArtworkImage(
                path: artworkPath,
                contentMode: .fill,
                fallbackMonogram: monogram,
                fallbackMarkSize: size * 0.30,
                knownSize: CGSize(width: size, height: size)
            )
            .frame(width: size, height: size)
            .clipped()
        }
        .focused($isFocused)

        #if os(tvOS)
        button
            .buttonStyle(.card)
            .buttonBorderShape(.circle)
        #else
        button
            .clipShape(Circle())
            .hoverEffect(.lift)
            .buttonStyle(.plain)
        #endif
    }
}
