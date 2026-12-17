import SwiftUI

/// An opaque card on the canvas: the sign-in, pairing and setup cards.
///
/// lune-brand v3 (The Glass Over Pictures Rule): content on the canvas sits on the opaque `surface`
/// (Graphite `#141417`, white in Light mode), never glass, because glass over nothing reads as a
/// grey slab. The card takes the brand's `card` radius (`LuneRadius.card`: 28pt on Apple TV, 24pt
/// on iPhone and iPad), a 1pt `tone` hairline at 8%, and the soft deep `stage` shadow.
public struct LuneSurfaceCard<Content: View>: View {
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let content: Content

    public init(
        cornerRadius: CGFloat = LuneRadius.card,
        padding: CGFloat = 32,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background(LuneColor.surface, in: shape)
            .overlay(shape.strokeBorder(LuneColor.tone.opacity(0.08), lineWidth: 1))
            .luneStageShadow()
    }
}
