import SwiftUI
import LuneKit
import LuneUI

/// The alphabet down the right edge of a library sorted by title. Tap a letter, or slide along the
/// strip, to jump there. Letters no title starts with are dimmed and lead to the next that has some.
struct LetterStrip: View {
    /// As wide as the margin beside the wall.
    let width: CGFloat
    let letters: TitleLetters
    let onJump: (String) async -> Void

    @State private var scrubbed: String?
    /// Counts touches, so tapping the same letter again goes back to it.
    @State private var touch = 0

    @State private var target: JumpKey?

    private struct JumpKey: Equatable {
        let letter: String?
        let touch: Int
    }

    private var shown: [String] {
        TitleLetters.order.filter { $0 != "other" || letters.present.contains($0) }
    }

    var body: some View {
        GeometryReader { proxy in
            let shown = shown
            let height = min(proxy.size.height, CGFloat(shown.count) * 17)
            let pitch = height / CGFloat(shown.count)
            let present = Set(letters.present)
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element) { index, letter in
                    // Too short for all of them: write every other one, all can still be reached.
                    Text(pitch >= 11.5 || index.isMultiple(of: 2) ? TitleLetters.glyph(letter) : "")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(letter == scrubbed ? LuneColor.inkStrong : LuneColor.inkSecondary)
                        .opacity(present.contains(letter) ? 1 : 0.35)
                        .frame(width: width, height: pitch)
                }
            }
            .overlay(alignment: .topTrailing) { bubble(shown: shown, pitch: pitch) }
            // Wider than the letters, to be easy to catch with a thumb.
            .padding(.leading, 8)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        if scrubbed == nil { touch += 1 }
                        let index = min(shown.count - 1, max(0, Int(value.location.y / pitch)))
                        guard let letter = letters.nearest(to: shown[index]) else { return }
                        if letter != scrubbed { scrubbed = letter }
                        target = JumpKey(letter: letter, touch: touch)
                    }
                    .onEnded { _ in scrubbed = nil }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .frame(width: width + 8)
        .sensoryFeedback(.selection, trigger: scrubbed) { _, new in new != nil }
        .task(id: target) {
            guard let letter = target?.letter else { return }
            // Sliding past letters doesn't fetch each one.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            await onJump(letter)
        }
        .accessibilityRepresentation {
            Menu("Jump to a letter") {
                ForEach(letters.present, id: \.self) { letter in
                    Button(TitleLetters.name(letter)) {
                        touch += 1
                        target = JumpKey(letter: letter, touch: touch)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func bubble(shown: [String], pitch: CGFloat) -> some View {
        if let scrubbed, let index = shown.firstIndex(of: scrubbed) {
            Text(TitleLetters.glyph(scrubbed))
                .font(.title2.weight(.bold))
                .foregroundStyle(LuneColor.onInkStrong)
                .frame(width: 52, height: 52)
                .background(Circle().fill(LuneColor.inkStrong))
                .offset(x: -(width + 18), y: (CGFloat(index) + 0.5) * pitch - 26)
                .allowsHitTesting(false)
        }
    }
}
