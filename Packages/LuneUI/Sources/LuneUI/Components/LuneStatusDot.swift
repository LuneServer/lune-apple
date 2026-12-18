import SwiftUI

/// A status shown as a coloured dot beside words (lune-brand v3, The Dot Plus Words Rule): the dot
/// never carries the meaning alone, and only the `live` dot is Lunar Blue. The live dot pulses
/// (still under Reduce Motion).
public struct LuneStatusDot: View {
    public enum Tone: Sendable, Hashable {
        case healthy
        case warning
        case danger
        /// Live server activity right now: Lunar Blue, pulsing.
        case live
        /// Settled, nothing to flag.
        case idle
    }

    private let label: String
    private let tone: Tone

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDim = false

    public init(_ label: String, tone: Tone) {
        self.label = label
        self.tone = tone
    }

    #if os(tvOS)
    private static let dotSize: CGFloat = 14
    private static let spacing: CGFloat = 10
    #else
    private static let dotSize: CGFloat = 10
    private static let spacing: CGFloat = 7
    #endif

    private var color: Color {
        switch tone {
        case .healthy: return LuneColor.healthy
        case .warning: return LuneColor.warning
        case .danger: return LuneColor.danger
        case .live: return LuneColor.telemetry
        case .idle: return LuneColor.tone.opacity(0.3)
        }
    }

    public var body: some View {
        HStack(spacing: Self.spacing) {
            Circle()
                .fill(color)
                .frame(width: Self.dotSize, height: Self.dotSize)
                .opacity(tone == .live && isDim ? 0.35 : 1)
            Text(label)
                .font(LuneFont.meta)
                .foregroundStyle(LuneColor.ink)
                .luneTabular()
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .task(id: tone) {
            // Start from full strength every time: a row scrolled back into view (or a dot that
            // went live again) re-runs this with `isDim` already true, and would sit dim and still.
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { isDim = false }
            guard tone == .live, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                isDim = true
            }
        }
    }
}
