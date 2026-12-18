import CoreGraphics

/// Ambient wash tokens from lune-brand v3 (`tokens.json` › `materials.ambientWash`, DESIGN.md
/// "Ambient wash"): the focused picture, blurred far past recognition, behind the whole view and
/// veiled with the canvas so type keeps its contrast. `LuneAmbientWash` draws it.
///
/// The brand states the blur in CSS pixels on a laptop; here it is in points per platform, and
/// the picture is decoded tiny and blurred once off the main thread rather than every frame.
public enum LuneAmbient {
    /// `1.6` — saturation applied to the picture before the veil (`saturate(1.6)`).
    public static let saturation: Double = 1.6

    /// `124%` — the picture overfills the screen so its blurred edges never show.
    public static let overscale: CGFloat = 1.24

    /// `0.85` / light `0.60` — strength of the picture over the canvas.
    public static func opacity(dark: Bool) -> Double {
        dark ? 0.85 : 0.60
    }

    /// Canvas veil from the top of the screen to the bottom, as canvas opacity at
    /// `veilLocations`: `38 / 62 / 80%` in dark, `55 / 78 / 90%` in light.
    public static func veil(dark: Bool) -> [Double] {
        dark ? [0.38, 0.62, 0.80] : [0.55, 0.78, 0.90]
    }

    /// Dark only: the brightest the room may get, as gamma-encoded luma of its bright end
    /// (95th percentile). Bright artwork is dimmed to this so white type keeps at least about
    /// 7:1 contrast over the room; typical film artwork already sits below it and is untouched.
    public static let darkLumaCap: Double = 0.22

    /// Where the three veil stops sit, top to bottom (lune-web `0% / 55% / 100%`).
    public static let veilLocations: [CGFloat] = [0, 0.55, 1]

    /// Gaussian blur standard deviation in points. The brand's `80px` is a laptop-scale value; the
    /// 1920pt-wide TV gets the same share of the screen width (about 5.5%).
    #if os(tvOS)
    public static let blurRadius: CGFloat = 106
    #else
    public static let blurRadius: CGFloat = 80
    #endif

    /// `64px` — long edge the artwork is decoded at. Anything finer is blurred away anyway.
    public static let decodeLongEdge: CGFloat = 64

    /// `256px` — long edge of the finished wash bitmap, stretched to fill the screen. Blurred at
    /// this size it has no detail left for the upscale to soften.
    public static let renderLongEdge: CGFloat = 256

    /// `200ms` — how long focus must rest on a picture before the room takes its colour, so a long
    /// swipe across a shelf or the wall doesn't strobe.
    public static let focusRest: Duration = .milliseconds(200)

    /// `100ms` — how long the next picture must stay next before the room starts rendering it
    /// ahead. Shorter than `focusRest` and the hero's own wait, so the render is ready first.
    public static let prepareRest: Duration = .milliseconds(100)

    /// `900ms` — how long a screen may show no picture (still loading) before the room fades back
    /// to the plain canvas. Shorter gaps keep the previous colour instead of dipping to black.
    public static let emptyHold: Duration = .milliseconds(900)

    /// At most this many pictures are stacked while cross-fading; older ones are dropped.
    public static let maxLayers = 3

    /// How far an artwork band's foot fades into the room. Longer than lune-web's `64px` hero
    /// mask: seen from the sofa, a short fade from the scrimmed picture to its brighter blurred
    /// room read as a line across the screen rather than a dissolve.
    #if os(tvOS)
    public static let footFade: CGFloat = 140
    #else
    public static let footFade: CGFloat = 112
    #endif
}
