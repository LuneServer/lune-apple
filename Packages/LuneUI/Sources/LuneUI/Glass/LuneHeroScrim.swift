import SwiftUI

/// Cinema-first eased bottom + left scrim for full-bleed Home Hero and Series/Item Detail backdrops.
///
/// Every layer is built on Scrim Ink (`LuneColor.scrimInk`, `#06070E`), the brand's near-black,
/// faintly cool scrim base (lune-brand v3, The Cinema Copy Rule), rather than pure black or the
/// canvas. Only the foot of the bottom floor is solid canvas, so the band meets the page below
/// without a seam. Guarantees legibility for silver and white type without muddy grey boxes.
public struct LuneHeroScrim: View {
    /// The left-to-right fade behind the title lockup.
    public enum LeftScrim: Sendable {
        /// No left fade (e.g. compact iPhone, where the text sits below the artwork).
        case none
        /// Heavy fade for the Home hero, whose title, overview and buttons sit over the artwork.
        case standard
        /// Lighter fade for item, series and collection pages, matching lune-web's
        /// `.lune-scrim-left-soft`: no solid band at the edge and clear by 60%, since their text
        /// overlaps only the lower part of the backdrop, which the bottom scrim already covers.
        case soft
    }

    public let leftScrim: LeftScrim
    public let includeTopVignette: Bool

    /// Inside a band that opens into the room (`luneCinemaBand(opensIntoRoom: true)`, Dark), the
    /// floor stops short of solid canvas: the artwork's foot dissolves into the room instead
    /// (`luneFadesIntoRoom()`), and a floor crushed to canvas first left a dark trough under the
    /// band's buttons with a lighter haze of room below it.
    @Environment(\.luneBandOpensIntoRoom) private var opensIntoRoom

    public init(
        leftScrim: LeftScrim = .standard,
        includeTopVignette: Bool = true
    ) {
        self.leftScrim = leftScrim
        self.includeTopVignette = includeTopVignette
    }

    public var body: some View {
        ZStack {
            // Subtle base atmospheric dim over bright frames
            Self.ink.opacity(0.18)

            // Eased bottom-up Scrim Ink floor: landing on solid canvas so the band meets the page,
            // or, opening into the room, levelling off so the foot can dissolve into it.
            LinearGradient(
                stops: opensIntoRoom ? Self.roomFloorStops : Self.canvasFloorStops,
                startPoint: .top,
                endPoint: .bottom
            )

            // Left-to-right editorial lockup scrim for AAA title & metadata legibility
            switch leftScrim {
            case .none:
                EmptyView()
            case .standard:
                LinearGradient(
                    stops: [
                        .init(color: Self.ink.opacity(0.92), location: 0.0),
                        .init(color: Self.ink.opacity(0.76), location: 0.22),
                        .init(color: Self.ink.opacity(0.44), location: 0.42),
                        .init(color: Self.ink.opacity(0.14), location: 0.62),
                        .init(color: .clear, location: 0.82),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            case .soft:
                // Same eased stops as lune-web's `.lune-scrim-left-soft`.
                LinearGradient(
                    stops: Self.softLeftStops.map { opacity, location in
                        .init(color: Self.ink.opacity(opacity), location: location)
                    },
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }

            // Soft top vignette beneath floating Liquid Glass tab bar
            if includeTopVignette {
                LinearGradient(
                    stops: [
                        .init(color: Self.ink.opacity(0.56), location: 0.0),
                        .init(color: Self.ink.opacity(0.24), location: 0.12),
                        .init(color: .clear, location: 0.26),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .allowsHitTesting(false)
    }

    /// The scrim base: Scrim Ink, fixed because copy on artwork is cinema-dark in both themes.
    private static let ink = LuneColor.scrimInk

    private static let canvasFloorStops: [Gradient.Stop] = [
        .init(color: .clear, location: 0.0),
        .init(color: ink.opacity(0.14), location: 0.30),
        .init(color: ink.opacity(0.46), location: 0.54),
        .init(color: ink.opacity(0.78), location: 0.74),
        .init(color: ink.opacity(0.96), location: 0.90),
        .init(color: LuneColor.canvas, location: 0.96),
        .init(color: LuneColor.canvas, location: 1.0),
    ]

    private static let roomFloorStops: [Gradient.Stop] = [
        .init(color: .clear, location: 0.0),
        .init(color: ink.opacity(0.12), location: 0.30),
        .init(color: ink.opacity(0.34), location: 0.54),
        .init(color: ink.opacity(0.50), location: 0.74),
        .init(color: ink.opacity(0.56), location: 1.0),
    ]

    /// (opacity, location) pairs for the soft left fade.
    private static let softLeftStops: [(Double, CGFloat)] = [
        (0.850, 0.000), (0.839, 0.048), (0.808, 0.093), (0.762, 0.135),
        (0.701, 0.174), (0.630, 0.212), (0.551, 0.247), (0.468, 0.283),
        (0.382, 0.317), (0.299, 0.353), (0.220, 0.388), (0.149, 0.426),
        (0.088, 0.465), (0.042, 0.507), (0.011, 0.552), (0.000, 0.600),
    ]
}

public extension View {
    /// Keeps an artwork band (the Home hero, the item / series / collection page headers) dark in
    /// both themes, like lune-web's `data-theme="dark"` hero bands: the band gets the dark canvas
    /// behind its artwork, and everything in it (scrim, ink, pills, glass buttons) resolves Dark.
    /// In Light mode a light scrim over dark artwork turned it a washed-out grey; now the band ends
    /// in a clean edge and the rest of the page stays Light.
    ///
    /// The band's floor stays the (dark) canvas rather than Scrim Ink: it is the ground the page
    /// continues on, not a scrim, and `LuneHeroScrim` lands on it so the two never show a seam.
    func luneCinemaBand() -> some View {
        background(LuneColor.canvas)
            .environment(\.colorScheme, .dark)
    }

    /// A page's hero band that opens into the screen-lit room: in Dark, with a `LuneAmbientWash`
    /// mounted, the band has no canvas floor of its own, so the room shows beneath its copy and
    /// its artwork's foot dissolves into the room (`luneFadesIntoRoom()`) instead of ending on a
    /// flat canvas strip. In Light it keeps the dark floor and its clean edge, exactly like
    /// `luneCinemaBand()`.
    func luneCinemaBand(opensIntoRoom: Bool) -> some View {
        modifier(LuneCinemaBandModifier(opensIntoRoom: opensIntoRoom))
    }

    /// Dissolves the foot of a band's artwork (over its scrim) into the room across
    /// `LuneAmbient.footFade` (lune-web's `64px` hero mask), inside a
    /// `luneCinemaBand(opensIntoRoom: true)` band. Elsewhere, and in Light, it does nothing and
    /// the scrim lands on the band's canvas floor as before. Apply it to the artwork layer.
    ///
    /// Drawn as a short strip of the room over the foot rather than a mask over the artwork, so
    /// only that strip is composited offscreen, not the whole hero.
    func luneFadesIntoRoom(length: CGFloat = LuneAmbient.footFade) -> some View {
        modifier(LuneFadesIntoRoomModifier(length: length))
    }
}

private struct LuneBandOpensIntoRoomKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var luneBandOpensIntoRoom: Bool {
        get { self[LuneBandOpensIntoRoomKey.self] }
        set { self[LuneBandOpensIntoRoomKey.self] = newValue }
    }
}

private struct LuneCinemaBandModifier: ViewModifier {
    let opensIntoRoom: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(LuneAmbientFocus.self) private var room: LuneAmbientFocus?

    func body(content: Content) -> some View {
        let showsRoom = opensIntoRoom && room != nil && colorScheme == .dark
        content
            .background(showsRoom ? Color.clear : LuneColor.canvas)
            .environment(\.luneBandOpensIntoRoom, showsRoom)
            .environment(\.colorScheme, .dark)
    }
}

private struct LuneFadesIntoRoomModifier: ViewModifier {
    let length: CGFloat

    static let easedFade: [Gradient.Stop] = stride(from: 0.0, through: 1.0, by: 0.125).map { t in
        .init(color: .black.opacity(t * t * (3 - 2 * t)), location: t)
    }

    @Environment(\.luneBandOpensIntoRoom) private var opensIntoRoom

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if opensIntoRoom {
                LuneAmbientWashSlice()
                    .mask {
                        // Eased (smoothstep), so the picture goes soft into the room with no line
                        // where the fade starts or ends.
                        LinearGradient(stops: Self.easedFade, startPoint: .top, endPoint: .bottom)
                    }
                    .frame(height: length)
                    // The whole masked strip, not just the slice inside it, runs into the 80pt TV
                    // safe area: the band's artwork is full-bleed, and a mask laid out in the safe
                    // area left the artwork's foot ending in a hard edge at both sides.
                    .ignoresSafeArea(edges: .horizontal)
                    .allowsHitTesting(false)
            }
        }
    }
}
