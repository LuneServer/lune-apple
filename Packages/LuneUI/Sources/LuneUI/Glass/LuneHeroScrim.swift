import SwiftUI

/// Cinema-first multi-stop Obsidian bottom + left gradient scrim for full-bleed
/// Home Hero and Series/Item Detail backdrops.
///
/// Guarantees AAA legibility for Lunar Silver and Pure White typography without
/// muddy gray boxes.
public struct LuneHeroScrim: View {
    public let includeLeftScrim: Bool
    public let includeTopVignette: Bool

    public init(
        includeLeftScrim: Bool = true,
        includeTopVignette: Bool = true
    ) {
        self.includeLeftScrim = includeLeftScrim
        self.includeTopVignette = includeTopVignette
    }

    public var body: some View {
        ZStack {
            // Subtle base atmospheric dim over bright frames
            LuneColor.canvas.opacity(0.18)

            // Smooth multi-stop bottom-up Obsidian floor gradient (seamless merge into canvas)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: LuneColor.canvas.opacity(0.14), location: 0.30),
                    .init(color: LuneColor.canvas.opacity(0.46), location: 0.54),
                    .init(color: LuneColor.canvas.opacity(0.78), location: 0.74),
                    .init(color: LuneColor.canvas.opacity(0.96), location: 0.90),
                    .init(color: LuneColor.canvas, location: 0.96),
                    .init(color: LuneColor.canvas, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Left-to-right editorial lockup scrim for AAA title & metadata legibility
            if includeLeftScrim {
                LinearGradient(
                    stops: [
                        .init(color: LuneColor.canvas.opacity(0.92), location: 0.0),
                        .init(color: LuneColor.canvas.opacity(0.76), location: 0.22),
                        .init(color: LuneColor.canvas.opacity(0.44), location: 0.42),
                        .init(color: LuneColor.canvas.opacity(0.14), location: 0.62),
                        .init(color: .clear, location: 0.82),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }

            // Soft top vignette beneath floating Liquid Glass tab bar
            if includeTopVignette {
                LinearGradient(
                    stops: [
                        .init(color: LuneColor.canvas.opacity(0.56), location: 0.0),
                        .init(color: LuneColor.canvas.opacity(0.24), location: 0.12),
                        .init(color: .clear, location: 0.26),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .allowsHitTesting(false)
    }
}
