import SwiftUI
import LuneKit
import LuneUI

/// The first letters of a library sorted by title, down the right margin beside the wall. Select
/// jumps to a letter; only letters with titles are here, so every step lands on something.
struct LetterStrip: View {
    static let width: CGFloat = 40

    let letters: [String]
    /// The letter still being fetched.
    let loading: String?
    var focusedLetter: FocusState<String?>.Binding
    let onSelect: (String) -> Void

    var body: some View {
        GeometryReader { proxy in
            let pitch = min(40, proxy.size.height / CGFloat(max(letters.count, 1)))
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    // Never disabled while it loads: that would throw focus off the strip.
                    Button { onSelect(letter) } label: {
                        LetterMark(letter: letter, isLoading: letter == loading)
                            .frame(width: Self.width, height: pitch)
                    }
                    .buttonStyle(LuneNoPlatterButtonStyle())
                    .focused(focusedLetter, equals: letter)
                    .accessibilityLabel(TitleLetters.name(letter))
                    .accessibilityHint("Jumps to these titles")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: Self.width)
        .focusSection()
    }
}

private struct LetterMark: View {
    let letter: String
    let isLoading: Bool

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        ZStack {
            if isFocused {
                Circle()
                    .fill(LuneColor.inkStrong)
                    .frame(width: 40, height: 40)
            }
            if isLoading {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.5)
                    .tint(isFocused ? LuneColor.onInkStrong : LuneColor.inkSecondary)
            } else {
                Text(TitleLetters.glyph(letter))
                    .font(.system(size: isFocused ? 24 : 21, weight: .semibold))
                    .foregroundStyle(isFocused ? LuneColor.onInkStrong : LuneColor.inkSecondary)
            }
        }
    }
}
