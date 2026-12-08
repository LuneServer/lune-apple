import SwiftUI
import LuneKit
import LuneUI

/// Renders active WebVTT subtitle cues cleanly inside the active picture frame
/// (above bottom letterbox bars for scope films, matching `lune-web`'s positioning)
/// with crisp living-room legibility, styled spans (`bold`, `italic`, `underline`),
/// drawn in the user's synced `SubtitleStyle` (size, colour, dark box, outline). Used by the
/// Apple Native Player on tvOS and iOS; the defaults are living-room sizes, iOS passes smaller ones.
public struct SubtitleOverlayView: View {
    public let cues: [WebVTTCue]
    public let videoSize: CGSize?
    public let style: SubtitleStyle
    /// Medium-size text, before the style's scale.
    public let baseFontSize: CGFloat
    public let horizontalPadding: CGFloat
    /// Space kept under the text inside the picture.
    public let bottomMargin: CGFloat

    public init(
        cues: [WebVTTCue],
        videoSize: CGSize? = nil,
        style: SubtitleStyle = .default,
        baseFontSize: CGFloat = 40,
        horizontalPadding: CGFloat = 120,
        bottomMargin: CGFloat = 44
    ) {
        self.cues = cues
        self.videoSize = videoSize
        self.style = style
        self.baseFontSize = baseFontSize
        self.horizontalPadding = horizontalPadding
        self.bottomMargin = bottomMargin
    }

    private var fontSize: CGFloat { baseFontSize * style.fontScale }
    /// Box padding and line spacing scale with the text.
    private var scale: CGFloat { baseFontSize / 40 }

    public var body: some View {
        GeometryReader { proxy in
            let bottomInset = computedBottomInset(in: proxy.size)

            VStack(spacing: 0) {
                Spacer(minLength: 0)

                if !cues.isEmpty {
                    VStack(spacing: 10 * scale) {
                        ForEach(cues) { cue in
                            Text(attributedText(for: cue))
                                .multilineTextAlignment(.center)
                                .lineSpacing(6 * scale)
                                .foregroundStyle(style.textColor)
                                .subtitleGlyphEffects(style, shadowOpacity: 0.9)
                                .padding(.horizontal, 24 * scale)
                                .padding(.vertical, 10 * scale)
                                .subtitleBox(style, opacity: 0.68)
                                .frame(maxWidth: 1440)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.bottom, bottomInset)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.12), value: cues.map(\.id))
    }

    /// Computes bottom inset so subtitles sit cleanly inside the active rendered video frame
    /// instead of floating too high on 16:9 or dipping into letterbox bars on 2.39:1 scope films.
    private func computedBottomInset(in stageSize: CGSize) -> CGFloat {
        var letterboxBottom: CGFloat = 0
        if stageSize.width > 0,
           stageSize.height > 0,
           let videoSize,
           videoSize.width > 0,
           videoSize.height > 0 {
            let renderedH = min(stageSize.height, stageSize.width / (videoSize.width / videoSize.height))
            letterboxBottom = max(0, ((stageSize.height - renderedH) / 2.0).rounded())
        }
        let insideFrame = letterboxBottom + bottomMargin
        return max(bottomMargin * 56 / 44, insideFrame)
    }

    private func attributedText(for cue: WebVTTCue) -> AttributedString {
        guard !cue.spans.isEmpty else {
            var fallback = AttributedString(cue.plainText)
            fallback.font = .system(size: fontSize, weight: .medium)
            return fallback
        }

        var result = AttributedString()
        for span in cue.spans {
            var segment = AttributedString(span.text)
            var font = Font.system(size: fontSize, weight: span.isBold ? .bold : .medium)
            if span.isItalic {
                font = font.italic()
            }
            segment.font = font
            if span.isUnderlined {
                segment.underlineStyle = .single
            }
            result.append(segment)
        }
        return result
    }
}
