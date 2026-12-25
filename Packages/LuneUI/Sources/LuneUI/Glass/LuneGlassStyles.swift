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

/// The one primary action in a context ("Play", "Resume", "Connect", "Sign in"): the brand's white
/// pill, with Pill Ink (`#0C0D12`) label and a filled glyph.
///
/// The One White Pill Rule, translated for each platform:
/// - **iPhone / iPad** have no focus, so the pill rests white, as on the web.
/// - **Apple TV:** white means focus (system buttons and the tab bar do the same), so the pill is
///   white only while focused, and default focus should land on it. At rest it keeps a primary
///   identity of its own: a stronger `tone` fill (24%, against the secondaries' glass) and the
///   filled glyph, so the primary still reads when focus is elsewhere on the screen.
///
/// Pass `progress` (0–1) when the action resumes playback: a thin track inside the pill's lower
/// edge shows how far in the viewer is, at rest and focused.
public struct LunePrimaryButton: View {
    private let title: String
    private let systemImage: String?
    private let progress: Double?
    private let action: () -> Void

    public init(
        _ title: String,
        systemImage: String? = nil,
        progress: Double? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.progress = progress
        self.action = action
    }

    private var resumeProgress: Double? {
        guard let progress, progress > 0 else { return nil }
        return min(progress, 1)
    }

    @Environment(\.luneIsBusy) private var isBusy

    public var body: some View {
        Button {
            if !isBusy { action() }
        } label: {
            LunePrimaryButtonLabel(title: title, systemImage: systemImage, progress: resumeProgress)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .accessibilityValue(resumeProgress.map { "\(Int(($0 * 100).rounded()))% watched" } ?? "")
    }
}

private struct LunePrimaryButtonLabel: View {
    let title: String
    let systemImage: String?
    let progress: Double?

    @Environment(\.isFocused) private var isFocused
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.luneIsBusy) private var isBusy

    #if os(tvOS)
    private static let font = Font.system(size: 24, weight: .semibold)
    private static let horizontalPadding: CGFloat = 32
    private static let minHeight: CGFloat = 60
    private static let trackHeight: CGFloat = 4
    private static let trackBottomInset: CGFloat = 9
    #else
    private static let font = Font.headline
    private static let horizontalPadding: CGFloat = 22
    private static let minHeight: CGFloat = 44
    private static let trackHeight: CGFloat = 3
    private static let trackBottomInset: CGFloat = 6
    #endif

    /// White: always on iOS; on tvOS only under focus (white means focus there).
    private var isWhite: Bool {
        #if os(tvOS)
        isFocused
        #else
        true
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
        .symbolVariant(.fill)
        .font(Self.font)
        .foregroundStyle(isWhite ? LuneColor.onAccent : LuneColor.ink)
        .lineLimit(1)
        .padding(.horizontal, Self.horizontalPadding)
        .frame(minHeight: Self.minHeight)
        .overlay(alignment: .bottom) {
            if let progress {
                progressTrack(progress)
            }
        }
        .background(
            Capsule()
                .fill(isWhite ? LuneColor.accent : LuneColor.tone.opacity(0.24))
        )
        .opacity(isEnabled ? (isBusy ? 0.7 : 1) : 0.5)
        .scaleEffect(isFocused ? 1.05 : 1.0)
        .luneFocusLift(isFocused)
        .animation(LuneMotion.ui, value: isFocused)
    }

    /// The web's `PillProgress`: a pill-ink track inside the lower edge, inset to the label.
    private func progressTrack(_ progress: Double) -> some View {
        Capsule()
            .fill(isWhite ? LuneColor.onAccent.opacity(0.15) : LuneColor.tone.opacity(0.18))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill((isWhite ? LuneColor.onAccent : LuneColor.ink).opacity(0.7))
                        .frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: Self.trackHeight)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.bottom, Self.trackBottomInset)
            .accessibilityHidden(true)
    }
}

// MARK: - Glass Control Chrome

extension EnvironmentValues {
    /// True inside a `LuneGlassCard`: controls there draw a plain tonal fill instead of their own
    /// glass. Each glass surface is a live blur of everything behind it, so glass on glass costs
    /// one more per control (a list of people with two buttons each stalled the focus engine on
    /// Apple TV) and looks muddy besides.
    @Entry public var luneIsOnGlass = false
}

/// The shared look of the secondary and icon glass buttons: system Liquid Glass at rest (a plain
/// tonal fill inside a `LuneGlassCard`), the tvOS white focus platter with a lift under focus.
///
/// Glass stays neutral (lune-brand v3: chrome adds no colour). A selected control (`isSelected`)
/// tints its glass with the neutral `tone` at 24%, matching `LuneGlassMenu` / `LuneGlassNavPill`.
private struct LuneGlassControlChrome<S: Shape>: ViewModifier {
    let shape: S
    let isFocused: Bool
    let isSelected: Bool
    let focusScale: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.luneIsOnGlass) private var isOnGlass

    private var glass: Glass {
        // Focused, the white platter replaces the glass outright: glass over it would tint the
        // platter with whatever sits behind (the room, a poster), and white must read as focus.
        if isFocused { return .identity }
        let base: Glass
        if isSelected {
            base = .regular.tint(LuneColor.tone.opacity(0.24))
        } else if colorScheme == .light {
            // Clear glass on a light canvas reads as white, the focus colour; a faint tone tint
            // keeps a resting control visibly grey.
            base = .regular.tint(LuneColor.tone.opacity(0.10))
        } else {
            base = .regular
        }
        #if os(iOS)
        return base.interactive()
        #else
        return base
        #endif
    }

    func body(content: Content) -> some View {
        surface(content)
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(isFocused ? focusScale : 1.0)
            .luneFocusLift(isFocused)
            .animation(LuneMotion.ui, value: isFocused)
    }

    @ViewBuilder
    private func surface(_ content: Content) -> some View {
        if isOnGlass {
            content.background {
                shape.fill(isFocused ? LuneColor.accent : LuneColor.tone.opacity(isSelected ? 0.28 : 0.12))
            }
        } else {
            content
                .background {
                    shape
                        .fill(LuneColor.accent)
                        .opacity(isFocused ? 1 : 0)
                }
                .glassEffect(glass, in: shape)
        }
    }
}

extension View {
    /// The secondary-control chrome of the glass button family: system Liquid Glass at rest, the
    /// white focus platter with a lift on tvOS focus, neutral tinted glass when selected. For a
    /// custom control that must match `LuneSecondaryGlassButton` (pair it with
    /// `LuneNoPlatterButtonStyle` and switch the label to `LuneColor.onAccent` while focused).
    public func luneGlassControl<S: Shape>(
        in shape: S,
        isFocused: Bool,
        isSelected: Bool = false,
        focusScale: CGFloat = 1.04
    ) -> some View {
        modifier(
            LuneGlassControlChrome(
                shape: shape,
                isFocused: isFocused,
                isSelected: isSelected,
                focusScale: focusScale
            )
        )
    }
}

// MARK: - Secondary Glass Button

/// Secondary action as a system Liquid Glass capsule ("Details", "Start over", "Switch Server",
/// filter pills), the same material as `LuneGlassMenu` and `LuneGlassNavPill`.
///
/// On tvOS the focused button turns into the white focus platter and lifts, and its label switches
/// to Pill Ink (`#0C0D12`) so it stays legible. `isActive` marks a selected pill (a filter or tab):
/// neutral tinted glass with the strong ink, never a colour.
public struct LuneSecondaryGlassButton: View {
    private let title: String
    private let systemImage: String?
    private let isActive: Bool
    private let minHeight: CGFloat?
    private let action: () -> Void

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

    @Environment(\.luneIsBusy) private var isBusy

    public var body: some View {
        Button {
            if !isBusy { action() }
        } label: {
            LuneSecondaryGlassButtonLabel(
                title: title,
                systemImage: systemImage,
                isActive: isActive,
                minHeight: minHeight
            )
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
    }
}

/// Reads focus from the environment rather than a `@FocusState` of its own, which would redraw
/// every button on screen on every move.
private struct LuneSecondaryGlassButtonLabel: View {
    let title: String
    let systemImage: String?
    let isActive: Bool
    let minHeight: CGFloat?

    @Environment(\.isFocused) private var isFocused

    var body: some View {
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
        .modifier(
            LuneGlassControlChrome(
                shape: Capsule(),
                isFocused: isFocused,
                isSelected: isActive,
                focusScale: 1.04
            )
        )
    }
}

// MARK: - Busy Buttons

extension EnvironmentValues {
    @Entry var luneIsBusy = false
}

extension View {
    /// Ignores presses on the Lune buttons inside while something they started is still running.
    /// Use it instead of `disabled`, which on Apple TV throws focus off the button just pressed.
    public func luneBusy(_ isBusy: Bool) -> some View {
        environment(\.luneIsBusy, isBusy)
    }
}

// MARK: - Circular Icon Glass Button

/// Circular system Liquid Glass icon button (Watchlist, Favourite, Watched, Audio & Subtitles,
/// Media Info).
///
/// On tvOS the focused button turns into the white focus platter and lifts; the glyph switches to
/// Pill Ink (`#0C0D12`), or to the light danger tone (`LuneColor.dangerOnLight`) for a danger glyph
/// such as a set favourite heart.
///
/// `tintColor` marks the button as selected (in the watchlist, watched, panel open). Its hue is
/// deliberately ignored: glass is never tinted with colour, so a selected button gets the neutral
/// selected glass and carries any meaning in its glyph and `foregroundColor` instead.
public struct LuneIconGlassButton: View {
    private let systemImage: String
    private let accessibilityLabelText: String
    private let tintColor: Color?
    private let foregroundColor: Color
    private let focusedForegroundColor: Color?
    private let size: CGFloat
    private let action: () -> Void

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

    public var body: some View {
        Button(action: action) {
            LuneIconGlassButtonLabel(
                systemImage: systemImage,
                isSelected: tintColor != nil,
                foregroundColor: foregroundColor,
                focusedForegroundColor: focusedForegroundColor,
                size: size
            )
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .accessibilityLabel(accessibilityLabelText)
    }
}

private struct LuneIconGlassButtonLabel: View {
    let systemImage: String
    let isSelected: Bool
    let foregroundColor: Color
    let focusedForegroundColor: Color?
    let size: CGFloat

    @Environment(\.isFocused) private var isFocused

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

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(resolvedForeground)
            .frame(width: size, height: size)
            .modifier(
                LuneGlassControlChrome(
                    shape: Circle(),
                    isFocused: isFocused,
                    isSelected: isSelected,
                    focusScale: 1.08
                )
            )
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
    private let minHeight: CGFloat?
    private let content: Content

    @FocusState private var isFocused: Bool

    public init(
        _ title: String,
        systemImage: String? = nil,
        isActive: Bool = false,
        showChevron: Bool = false,
        minHeight: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.showChevron = showChevron
        self.minHeight = minHeight
        self.content = content()
    }

    public var body: some View {
        #if os(tvOS)
        // tvOS: the glass family's own chrome (white platter on focus, never tinted by the room),
        // so a menu pill matches the buttons beside it.
        Menu {
            content
        } label: {
            label
                .luneGlassControl(in: Capsule(), isFocused: isFocused, isSelected: isActive)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
        #else
        Menu {
            content
        } label: {
            label
        }
        .buttonStyle(.glass)
        .tint(isActive ? LuneColor.tone.opacity(0.24) : nil)
        .buttonBorderShape(.capsule)
        .focused($isFocused)
        #endif
    }

    @ViewBuilder
    private var label: some View {
        if let minHeight {
            // Sized like a `LuneSecondaryGlassButton` with the same `minHeight`, so a menu
            // (More, Season) sits level with the action pills beside it.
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
            LuneGlassMenuLabel(
                title,
                systemImage: systemImage,
                isActive: isActive,
                isFocused: isFocused,
                showChevron: showChevron
            )
            #if os(tvOS)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            #endif
        }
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
        #if os(tvOS)
        NavigationLink(value: value) {
            LuneGlassPillLabel(
                title,
                systemImage: systemImage,
                isActive: isActive,
                isFocused: isFocused
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .luneGlassControl(in: Capsule(), isFocused: isFocused, isSelected: isActive)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
        #else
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
        #endif
    }
}

// MARK: - Metadata Pill

/// Static metadata label (`4K`, `HDR10`, `5.1`, ratings, an edition, a server host).
///
/// Despite its name this is no longer glass: it renders as the quiet, non-glass `LuneChip`, because
/// glass is for controls over pictures (lune-brand v3, The Glass Over Pictures Rule) and a row of
/// glass bubbles turned detail metadata into a toolbar. Kept so existing call sites stay
/// source-compatible; prefer `LuneChip` in new code.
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
        LuneChip(text, systemImage: systemImage, foregroundColor: foregroundColor)
    }
}

// MARK: - Telemetry Pill

/// Lunar Blue (`#64D2FF` / light `#0071E3`) pill for **live server activity only** (The Live Blue
/// Rule): a request downloading right now, active stream / hardware telemetry. Static facts about a
/// title (`DUAL AUDIO`, `Forced`, a settled request status) use `LuneChip`.
///
/// It floats over video, so it is glass, tinted no further than the brand's
/// `accent-telemetry-soft` (13% on dark, 10% on light); the blue otherwise lives in the label.
public struct LuneTelemetryPill: View {
    private let text: String
    private let systemImage: String?

    @Environment(\.colorScheme) private var colorScheme

    public init(_ text: String, systemImage: String? = nil) {
        self.text = text
        self.systemImage = systemImage
    }

    #if os(tvOS)
    private static let horizontalPadding: CGFloat = 12
    private static let verticalPadding: CGFloat = 3
    #else
    private static let horizontalPadding: CGFloat = 8
    private static let verticalPadding: CGFloat = 2
    #endif

    public var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
            }
            Text(text)
                .tracking(LuneFont.Tracking.pill)
                .luneTabular()
        }
        .font(LuneFont.meta)
        .foregroundStyle(LuneColor.telemetry)
        .lineLimit(1)
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, Self.verticalPadding)
        .glassEffect(
            .regular.tint(LuneColor.telemetry.opacity(colorScheme == .light ? 0.10 : 0.13)),
            in: Capsule()
        )
    }
}

// MARK: - Glass Card Container

/// Translucent Liquid Glass card for content that floats over pictures or video: player panels and
/// overlays, sheets over artwork.
///
/// Not for cards on the plain canvas (sign-in, pairing, setup): glass over nothing reads as a grey
/// slab, so those use the opaque `LuneSurfaceCard` (lune-brand v3, The Glass Over Pictures Rule).
///
/// Only the card is glass: Lune's controls inside it draw plain fills (`luneIsOnGlass`).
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
            .environment(\.luneIsOnGlass, true)
            .padding(padding)
            .glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
    }
}
