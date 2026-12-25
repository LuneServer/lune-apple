import SwiftUI

/// The picture behind a page's heading. A title with no wide picture shows its poster upright
/// beside the text, on the room its colours light, rather than stretched and cropped across the
/// band (lune-web's `DetailHero`).
public struct LuneHeroPicture: View {
    /// Where an upright poster stands in the band. It is as tall as the insets and `maxHeight` let
    /// it be, from the top down, so a band that grows doesn't move it.
    public struct PosterPlacement: Sendable {
        let alignment: HorizontalAlignment
        let maxHeight: CGFloat
        let insets: EdgeInsets

        public init(alignment: HorizontalAlignment = .trailing, maxHeight: CGFloat = .infinity, insets: EdgeInsets) {
            self.alignment = alignment
            self.maxHeight = maxHeight
            self.insets = insets
        }
    }

    private let backdropPath: String?
    private let posterPath: String?
    private let placement: PosterPlacement
    private let scrim: LuneHeroScrim?
    private let fallbackMonogram: String?
    private let fallbackMarkSize: CGFloat
    private let onShown: (@MainActor (String) -> Void)?

    @Environment(\.luneBandOpensIntoRoom) private var opensIntoRoom

    /// - Parameter scrim: Drawn over a wide picture only; an upright poster leaves the text clear.
    public init(
        backdropPath: String?,
        posterPath: String?,
        placement: PosterPlacement,
        scrim: LuneHeroScrim? = nil,
        fallbackMonogram: String? = nil,
        fallbackMarkSize: CGFloat = 80,
        onShown: (@MainActor (String) -> Void)? = nil
    ) {
        self.backdropPath = backdropPath
        self.posterPath = posterPath
        self.placement = placement
        self.scrim = scrim
        self.fallbackMonogram = fallbackMonogram
        self.fallbackMarkSize = fallbackMarkSize
        self.onShown = onShown
    }

    /// Whether a title with these pictures gets the upright poster.
    public static func usesPoster(backdropPath: String?, posterPath: String?) -> Bool {
        (backdropPath ?? "").isEmpty && !(posterPath ?? "").isEmpty
    }

    public var body: some View {
        if Self.usesPoster(backdropPath: backdropPath, posterPath: posterPath) {
            tint
                .overlay(alignment: Alignment(horizontal: placement.alignment, vertical: .top)) { poster }
        } else {
            LuneArtworkImage(
                path: backdropPath,
                contentMode: .fill,
                alignment: .top,
                fallbackMonogram: fallbackMonogram,
                fallbackMarkSize: fallbackMarkSize,
                onShown: onShown
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay { scrim }
        }
    }

    /// The room itself where the band opens into it, else a faint glow on the dark band.
    @ViewBuilder
    private var tint: some View {
        if opensIntoRoom {
            Color.clear
        } else {
            LinearGradient(
                colors: [Color.white.opacity(0.12), Color.white.opacity(0.02)],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )
            // Gone by the foot, so no line shows where the band carries on below the picture.
            .mask { LinearGradient(colors: [.black, .clear], startPoint: .center, endPoint: .bottom) }
        }
    }

    private var poster: some View {
        let shape = RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
        return Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                LuneArtworkImage(path: posterPath, alignment: .top, fallbackMarkSize: 56, onShown: onShown)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
            .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
            .frame(maxHeight: placement.maxHeight, alignment: .top)
            .padding(placement.insets)
            .accessibilityHidden(true)
    }
}
