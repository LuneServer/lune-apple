import SwiftUI

/// Pure SwiftUI vector rendering of the canonical Lune Horizon mark
/// (`lune-brand/svg/lune-mark.svg`): a rising semi-circle moon above three
/// progressively tapering reflection bars in the Lunar Silver-to-White gradient.
///
/// By default, applies `>= 25%` clearspace padding around the mark height per `BRAND.md`.
public struct LuneHorizonMark: View {
    public let size: CGFloat
    public let includeClearspace: Bool
    public let monochromeColor: Color?

    /// Creates a Lune Horizon mark.
    /// - Parameters:
    ///   - size: Rendered height/width of the 64×64 mark artwork in points.
    ///   - includeClearspace: When `true` (default), pads all sides by 25% of `size` to enforce brand clearspace.
    ///   - monochromeColor: Optional single-color override (e.g. subtle placeholder watermark). When `nil`, uses the canonical Lunar Silver metallic gradient.
    public init(
        size: CGFloat = 48,
        includeClearspace: Bool = true,
        monochromeColor: Color? = nil
    ) {
        self.size = size
        self.includeClearspace = includeClearspace
        self.monochromeColor = monochromeColor
    }

    public var body: some View {
        Canvas(rendersAsynchronously: false) { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 64.0
            let originX = (canvasSize.width - 64.0 * scale) / 2.0
            let originY = (canvasSize.height - 64.0 * scale) / 2.0

            context.translateBy(x: originX, y: originY)
            context.scaleBy(x: scale, y: scale)

            // 1. Rising semi-circle moon:
            //    SVG: <path d="M 13.11 33.5 A 19 19 0 1 1 50.89 33.5 Z" />
            //    Center (32, 31.4585), radius 19, sweeping clockwise over top from 173.832° to 6.168°.
            let moonCenter = CGPoint(x: 32.0, y: 31.45848)
            let moonRadius: CGFloat = 19.0
            let horizonAngle = Angle.degrees(6.16815)

            var moonPath = Path()
            moonPath.addArc(
                center: moonCenter,
                radius: moonRadius,
                startAngle: Angle.degrees(180.0) - horizonAngle,
                endAngle: horizonAngle,
                clockwise: false
            )
            moonPath.closeSubpath()

            fillShape(moonPath, in: &context, opacity: 1.0)

            // 2. Three progressively tapering reflection bars from `lune-mark.svg`:
            //    Bar 1: x=10, y=37.5, width=44, height=3.2, rx=1.6, opacity=0.90
            //    Bar 2: x=17, y=43.7, width=30, height=2.8, rx=1.4, opacity=0.55
            //    Bar 3: x=24, y=49.5, width=16, height=2.4, rx=1.2, opacity=0.28
            let bars: [(rect: CGRect, cornerRadius: CGFloat, opacity: Double)] = [
                (CGRect(x: 10, y: 37.5, width: 44, height: 3.2), 1.6, 0.90),
                (CGRect(x: 17, y: 43.7, width: 30, height: 2.8), 1.4, 0.55),
                (CGRect(x: 24, y: 49.5, width: 16, height: 2.4), 1.2, 0.28),
            ]

            for bar in bars {
                let path = Path(roundedRect: bar.rect, cornerRadius: bar.cornerRadius)
                fillShape(path, in: &context, opacity: bar.opacity)
            }
        }
        .frame(width: size, height: size)
        .padding(includeClearspace ? size * 0.25 : 0)
        .accessibilityLabel("Lune")
    }

    private func fillShape(_ path: Path, in context: inout GraphicsContext, opacity: Double) {
        let bounds = path.boundingRect
        context.drawLayer { layer in
            layer.opacity = opacity
            if let monochromeColor {
                layer.fill(path, with: .color(monochromeColor))
            } else {
                let gradient = Gradient(stops: [
                    .init(color: LuneColor.horizonStart, location: 0.0),
                    .init(color: LuneColor.horizonMid, location: 0.65),
                    .init(color: LuneColor.horizonEnd, location: 1.0),
                ])
                layer.fill(
                    path,
                    with: .linearGradient(
                        gradient,
                        startPoint: CGPoint(x: bounds.midX, y: bounds.minY),
                        endPoint: CGPoint(x: bounds.midX, y: bounds.maxY)
                    )
                )
            }
        }
    }
}
