import SwiftUI
import UIKit
import LuneUI

/// A full, never-clamped block of body text that is exactly as tall as its content until it runs
/// out of room, and from then on scrolls with the Siri Remote.
///
/// SwiftUI can't scroll a single text block taller than its viewport on tvOS (a focused view is
/// only scrolled into view, not panned through), so this wraps a selectable, non-editable
/// `UITextView`, which tvOS makes focusable and pans with touch-surface swipes. It only accepts
/// focus while its text overflows, so a short overview never becomes an extra focus stop, and
/// at the scroll ends the focus engine moves on to the neighbouring views (no focus trap).
///
/// Height: `sizeThatFits` reports `min(text height, offered height)`, so inside a `VStack` it
/// takes only the space left after the fixed header and buttons.
struct ScrollingOverviewText: View {
    let text: String
    var fontSize: CGFloat = 27
    var lineSpacing: CGFloat = 6
    var color: Color = LuneColor.inkSecondary

    @State private var isFocused = false
    @State private var isScrollable = false

    var body: some View {
        OverviewTextView(
            text: text,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            color: UIColor(color),
            isFocused: $isFocused,
            isScrollable: $isScrollable
        )
        // Focus cue: a soft tone plate drawn outside the text's frame (negative padding), so
        // focusing never changes the text's width or line breaks.
        .background(
            RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                .fill(LuneColor.tone.opacity(isFocused ? 0.10 : 0))
                .padding(-16)
        )
        // "More below" hint in the column's right margin while the text overflows.
        .overlay(alignment: .bottomTrailing) {
            if isScrollable && !isFocused {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LuneColor.inkMuted)
                    .offset(x: 30)
                    .accessibilityHidden(true)
            }
        }
        .animation(.easeOut(duration: 0.18), value: isFocused)
    }
}

private struct OverviewTextView: UIViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let color: UIColor
    @Binding var isFocused: Bool
    @Binding var isScrollable: Bool

    func makeUIView(context: Context) -> FocusableTextView {
        let view = FocusableTextView()
        view.backgroundColor = .clear
        view.isSelectable = true
        view.isScrollEnabled = true
        view.showsVerticalScrollIndicator = true
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.clipsToBounds = true
        view.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.onFocusChange = { focused in
            if isFocused != focused { isFocused = focused }
        }
        view.onScrollableChange = { scrollable in
            if isScrollable != scrollable { isScrollable = scrollable }
        }
        return view
    }

    func updateUIView(_ view: FocusableTextView, context: Context) {
        let attributed = attributedText
        if view.attributedText != attributed {
            view.attributedText = attributed
            view.setContentOffset(.zero, animated: false)
        }
        view.onFocusChange = { focused in
            if isFocused != focused { isFocused = focused }
        }
        view.onScrollableChange = { scrollable in
            if isScrollable != scrollable { isScrollable = scrollable }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FocusableTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 820
        guard width > 0, width.isFinite else { return nil }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let contentHeight = ceil(fitting.height)
        let height: CGFloat
        if let offered = proposal.height, offered.isFinite {
            height = min(contentHeight, max(0, offered))
        } else {
            height = contentHeight
        }
        return CGSize(width: width, height: height)
    }

    private var attributedText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        return NSAttributedString(
            string: text,
            attributes: [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .regular),
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }
}

final class FocusableTextView: UITextView {
    var onFocusChange: ((Bool) -> Void)?
    var onScrollableChange: ((Bool) -> Void)?
    private var lastScrollable = false

    /// True while the text is taller than the visible area.
    private var overflows: Bool {
        contentSize.height > bounds.height + 1
    }

    override var canBecomeFocused: Bool {
        overflows
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scrollable = overflows
        if scrollable != lastScrollable {
            lastScrollable = scrollable
            onScrollableChange?(scrollable)
            setNeedsFocusUpdate()
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        if focused || context.previouslyFocusedView === self {
            onFocusChange?(focused)
        }
    }
}
