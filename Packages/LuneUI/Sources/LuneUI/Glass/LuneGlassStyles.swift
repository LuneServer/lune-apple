import SwiftUI

// MARK: - Custom No-Platter ButtonStyle (tvOS)

/// Custom `ButtonStyle` that completely suppresses tvOS's default `PlainButtonStyle`
/// opaque grey focus platter so custom Liquid Glass pills and synopsis buttons render cleanly
/// with zero overlapping background halo.
public struct LuneNoPlatterButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Primary CTA Button

/// Primary cinema CTA ("Play", "Resume", "Connect") rendered as a luminous Pure White (`#FFFFFF`)
/// Liquid Glass capsule with Obsidian (`#09090B`) bold SF Pro ink for AAA contrast both unfocused
/// and focused.
public struct LunePrimaryButton: View {
    private let title: String
    private let systemImage: String?
    private let action: () -> Void

    public init(
        _ title: String,
        systemImage: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            LunePrimaryButtonLabel(title: title, systemImage: systemImage)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
    }
}

private struct LunePrimaryButtonLabel: View {
    let title: String
    let systemImage: String?

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .font(.system(size: 24, weight: .semibold))
        .foregroundStyle(isFocused ? LuneColor.onAccent : LuneColor.ink)
        .padding(.horizontal, 32)
        .frame(minHeight: 60)
        .background(
            Capsule()
                .fill(isFocused ? Color.white : LuneColor.tone.opacity(0.12))
        )
        .overlay(
            Capsule()
                .strokeBorder(LuneColor.tone.opacity(isFocused ? 0 : 0.16), lineWidth: 1)
        )
        .scaleEffect(isFocused ? 1.05 : 1.0)
        .animation(.easeOut(duration: 0.16), value: isFocused)
    }
}

// MARK: - Secondary Glass Button

/// Secondary translucent Liquid Glass capsule button ("Details", "Start Over", filter pills).
///
/// Switches foreground ink to Obsidian (`#09090B`) when focused so text remains AAA-legible
/// on tvOS 26+'s bright focused glass pill.
public struct LuneSecondaryGlassButton: View {
    private let title: String
    private let systemImage: String?
    private let isActive: Bool
    private let minHeight: CGFloat?
    private let action: () -> Void

    @FocusState private var isFocused: Bool

    public init(
        _ title: String,
        systemImage: String? = nil,
        isActive: Bool = false,
        minHeight: CGFloat? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.minHeight = minHeight
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Group {
                if let minHeight {
                    Group {
                        if let systemImage {
                            Label(title, systemImage: systemImage)
                        } else {
                            Text(title)
                        }
                    }
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isFocused ? LuneColor.onAccent : (isActive ? LuneColor.inkStrong : LuneColor.ink))
                    .luneTabular()
                    .padding(.horizontal, 26)
                    .frame(minHeight: minHeight)
                } else {
                    LuneGlassPillLabel(
                        title,
                        systemImage: systemImage,
                        isActive: isActive,
                        isFocused: isFocused
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
            .background(
                Capsule()
                    .fill(
                        isFocused
                            ? Color.white
                            : (isActive ? LuneColor.tone.opacity(0.32) : LuneColor.tone.opacity(0.12))
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isFocused
                            ? Color.clear
                            : (isActive ? LuneColor.tone.opacity(0.6) : LuneColor.tone.opacity(0.18)),
                        lineWidth: 1
                    )
            )
            .scaleEffect(isFocused ? 1.04 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isFocused)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
    }
}

// MARK: - Circular Icon Glass Button

/// Circular Liquid Glass icon button (Watchlist, Favorite, Watched, Audio/Subs, Media Info).
///
/// Automatically switches icon ink to Obsidian (`#09090B`) — or high-contrast crimson (`LuneColor.dangerOnLight`)
/// for active danger/favorite states — when focused on tvOS 26+'s bright glass surface.
public struct LuneIconGlassButton: View {
    private let systemImage: String
    private let accessibilityLabelText: String
    private let tintColor: Color?
    private let foregroundColor: Color
    private let focusedForegroundColor: Color?
    private let size: CGFloat
    private let action: () -> Void

    @FocusState private var isFocused: Bool

    public init(
        systemImage: String,
        accessibilityLabel: String,
        tintColor: Color? = nil,
        foregroundColor: Color = LuneColor.ink,
        focusedForegroundColor: Color? = nil,
        size: CGFloat = 60,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.accessibilityLabelText = accessibilityLabel
        self.tintColor = tintColor
        self.foregroundColor = foregroundColor
        self.focusedForegroundColor = focusedForegroundColor
        self.size = size
        self.action = action
    }

    private var resolvedForeground: Color {
        guard isFocused else { return foregroundColor }
        if let focusedForegroundColor {
            return focusedForegroundColor
        }
        if foregroundColor == LuneColor.danger {
            return LuneColor.dangerOnLight
        }
        return LuneColor.onAccent
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(resolvedForeground)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(isFocused ? Color.white : (tintColor ?? LuneColor.tone.opacity(0.12)))
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            isFocused ? Color.clear : LuneColor.tone.opacity(0.16),
                            lineWidth: 1
                        )
                )
                .scaleEffect(isFocused ? 1.08 : 1.0)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
        .accessibilityLabel(accessibilityLabelText)
    }
}

// MARK: - Focus-Aware Glass Pill Labels, Menus & Navigation Pills

/// Reusable focus-aware label for interactive Liquid Glass capsule buttons, `Menu` triggers,
/// and `NavigationLink` pills.
public struct LuneGlassPillLabel: View {
    private let title: String
    private let systemImage: String?
    private let isActive: Bool
    private let isFocused: Bool

    public init(
        _ title: String,
        systemImage: String? = nil,
        isActive: Bool = false,
        isFocused: Bool = false
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.isFocused = isFocused
    }

    private var foregroundColor: Color {
        if isFocused {
            return LuneColor.onAccent
        }
        return isActive ? LuneColor.inkStrong : LuneColor.ink
    }

    public var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .font(.system(size: 20, weight: isActive ? .semibold : .medium))
        .foregroundStyle(foregroundColor)
        .luneTabular()
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }
}

/// Reusable focus-aware label for `Menu` triggers with optional disclosure chevron.
public struct LuneGlassMenuLabel: View {
    private let title: String
    private let systemImage: String?
    private let isActive: Bool
    private let isFocused: Bool
    private let showChevron: Bool

    public init(
        _ title: String,
        systemImage: String? = nil,
        isActive: Bool = false,
        isFocused: Bool = false,
        showChevron: Bool = false
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.isFocused = isFocused
        self.showChevron = showChevron
    }

    private var foregroundColor: Color {
        if isFocused {
            return LuneColor.onAccent
        }
        return isActive ? LuneColor.inkStrong : LuneColor.ink
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
            }
            Text(title)
                .font(.system(size: 20, weight: .medium))
                .luneTabular()
            if showChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .opacity(0.75)
            }
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }
}

/// Focus-aware Liquid Glass `Menu` capsule for library filter bars and pickers.
public struct LuneGlassMenu<Content: View>: View {
    private let title: String
    private let systemImage: String?
    private let isActive: Bool
    private let showChevron: Bool
    private let content: Content

    @FocusState private var isFocused: Bool

    public init(
        _ title: String,
        systemImage: String? = nil,
        isActive: Bool = false,
        showChevron: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.showChevron = showChevron
        self.content = content()
    }

    public var body: some View {
        Menu {
            content
        } label: {
            LuneGlassMenuLabel(
                title,
                systemImage: systemImage,
                isActive: isActive,
                isFocused: isFocused,
                showChevron: showChevron
            )
        }
        .buttonStyle(.glass)
        .tint(isActive ? LuneColor.tone.opacity(0.24) : nil)
        .buttonBorderShape(.capsule)
        .focused($isFocused)
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

/// Focus-aware Liquid Glass `NavigationLink` capsule for Discover genre, studio, and person pills.
public struct LuneGlassNavPill<Destination: Hashable>: View {
    private let title: String
    private let systemImage: String?
    private let isActive: Bool
    private let value: Destination

    @FocusState private var isFocused: Bool

    public init(
        _ title: String,
        systemImage: String? = nil,
        isActive: Bool = false,
        value: Destination
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.value = value
    }

    public var body: some View {
        NavigationLink(value: value) {
            LuneGlassPillLabel(
                title,
                systemImage: systemImage,
                isActive: isActive,
                isFocused: isFocused
            )
        }
        .buttonStyle(.glass)
        .tint(isActive ? LuneColor.tone.opacity(0.24) : nil)
        .buttonBorderShape(.capsule)
        .focused($isFocused)
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

// MARK: - Glass Pill

/// Non-interactive Liquid Glass metadata pill (`4K`, `HDR10`, `5.1`, ratings, genres).
public struct LuneGlassPill: View {
    private let text: String
    private let systemImage: String?
    private let foregroundColor: Color

    public init(
        _ text: String,
        systemImage: String? = nil,
        foregroundColor: Color = LuneColor.ink
    ) {
        self.text = text
        self.systemImage = systemImage
        self.foregroundColor = foregroundColor
    }

    public var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .tracking(0.3)
                .luneTabular()
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(LuneColor.tone.opacity(0.18), lineWidth: 0.75)
        )
    }
}

// MARK: - Telemetry Pill

/// Lunar Blue (`#64D2FF` / light `#0071E3`) pill for **live server activity only** (The Live Blue
/// Rule): a request downloading right now, active stream / hardware telemetry. Static facts about a
/// title (`DUAL AUDIO`, `Forced`, a settled request status) use `LuneGlassPill`.
public struct LuneTelemetryPill: View {
    private let text: String
    private let systemImage: String?

    public init(_ text: String, systemImage: String? = nil) {
        self.text = text
        self.systemImage = systemImage
    }

    public var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .tracking(0.3)
                .luneTabular()
        }
        .foregroundStyle(LuneColor.telemetry)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .glassEffect(
            // The brand's `accent-telemetry-soft` (13%).
            .regular.tint(LuneColor.telemetry.opacity(0.13)),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(LuneColor.telemetry.opacity(0.32), lineWidth: 0.75)
        )
    }
}

// MARK: - Glass Card Container

/// Translucent Liquid Glass card container for onboarding, device pairing, Up Next overlays, and sheets.
public struct LuneGlassCard<Content: View>: View {
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let content: Content

    public init(
        cornerRadius: CGFloat = LuneRadius.hero,
        padding: CGFloat = 32,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
    }
}
