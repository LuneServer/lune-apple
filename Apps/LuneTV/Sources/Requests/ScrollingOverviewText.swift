import SwiftUI
import UIKit
import LuneUI

/// A full, never-clamped block of body text that is exactly as tall as its content until it runs
/// out of room, and from then on scrolls with the Siri Remote (both touch-surface swipes and
/// clickpad / D-pad arrow presses).
///
/// SwiftUI can't scroll a single text block taller than its viewport on tvOS (a focused view is
/// only scrolled into view, not panned through), so this wraps a selectable, non-editable
/// `UITextView`, which tvOS makes focusable and pans with touch-surface swipes while
/// `FocusableTextView` also handles `.upArrow`/`.downArrow` presses and keeps focus inside until
/// the scroll reaches an edge. It only accepts focus while its text overflows, so a short overview
/// never becomes an extra focus stop, and at the scroll ends the focus engine moves on to the
/// neighbouring views (no focus trap).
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

    /// The SwiftUI colour scheme, which a forced-dark sheet (`luneCinemaBand`) sets without
    /// changing the window's: the text view follows it, not the window, or adaptive ink stays
    /// dark grey on the dark sheet in Light mode.
    @Environment(\.colorScheme) private var colorScheme

    private var userInterfaceStyle: UIUserInterfaceStyle {
        colorScheme == .dark ? .dark : .light
    }

    func makeUIView(context: Context) -> FocusableTextView {
        let view = FocusableTextView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        view.isSelectable = true
        view.isScrollEnabled = true
        view.bounces = true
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
        view.overrideUserInterfaceStyle = userInterfaceStyle
        let attributed = attributedText
        if view.attributedText != attributed {
            view.attributedText = attributed
            view.setContentOffset(.zero, animated: false)
            view.setNeedsLayout()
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
                .foregroundColor: color.resolvedColor(with: UITraitCollection(userInterfaceStyle: userInterfaceStyle)),
                .paragraphStyle: paragraph
            ]
        )
    }
}

final class FocusableTextView: UITextView {
    var onFocusChange: ((Bool) -> Void)?
    var onScrollableChange: ((Bool) -> Void)?
    private var lastScrollable = false
    private var consumedPressTypes: Set<UIPress.PressType> = []

    /// Full laid-out height of the text at the current width.
    /// TextKit 2 updates `contentSize` lazily, so measuring via `sizeThatFits`
    /// keeps overflow detection and scroll limits accurate on the first layout pass.
    private var effectiveContentHeight: CGFloat {
        guard bounds.width > 0 else { return contentSize.height }
        let measured = ceil(sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height)
        return max(contentSize.height, measured)
    }

    private var maxOffsetY: CGFloat {
        max(0, effectiveContentHeight - bounds.height)
    }

    /// True while the text is taller than the visible area.
    private var overflows: Bool {
        maxOffsetY > 1
    }

    private var canScrollUp: Bool {
        overflows && contentOffset.y > 1
    }

    private var canScrollDown: Bool {
        overflows && contentOffset.y < maxOffsetY - 1
    }

    override var canBecomeFocused: Bool {
        overflows
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let textLayoutManager {
            textLayoutManager.ensureLayout(for: textLayoutManager.documentRange)
        }
        let scrollable = overflows
        if scrollable != lastScrollable {
            lastScrollable = scrollable
            let callback = onScrollableChange
            DispatchQueue.main.async {
                callback?(scrollable)
            }
            setNeedsFocusUpdate()
        }
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        guard context.previouslyFocusedView === self,
              context.nextFocusedView !== self else {
            return super.shouldUpdateFocus(in: context)
        }
        if context.focusHeading.contains(.down), canScrollDown {
            return false
        }
        if context.focusHeading.contains(.up), canScrollUp {
            return false
        }
        return super.shouldUpdateFocus(in: context)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        if focused {
            flashScrollIndicators()
        }
        if focused || context.previouslyFocusedView === self {
            let callback = onFocusChange
            DispatchQueue.main.async {
                callback?(focused)
            }
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var remaining: Set<UIPress> = []
        for press in presses {
            switch press.type {
            case .downArrow where canScrollDown:
                consumedPressTypes.insert(press.type)
                scrollByStep(direction: 1)
            case .upArrow where canScrollUp:
                consumedPressTypes.insert(press.type)
                scrollByStep(direction: -1)
            default:
                remaining.insert(press)
            }
        }
        if !remaining.isEmpty {
            super.pressesBegan(remaining, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let remaining = presses.filter { consumedPressTypes.remove($0.type) == nil }
        if !remaining.isEmpty {
            super.pressesEnded(remaining, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let remaining = presses.filter { consumedPressTypes.remove($0.type) == nil }
        if !remaining.isEmpty {
            super.pressesCancelled(remaining, with: event)
        }
    }

    private func scrollByStep(direction: CGFloat) {
        let step = max(140, floor(bounds.height * 0.5))
        let targetY = min(maxOffsetY, max(0, contentOffset.y + direction * step))
        guard abs(targetY - contentOffset.y) > 0.5 else { return }
        setContentOffset(CGPoint(x: contentOffset.x, y: targetY), animated: true)
        flashScrollIndicators()
    }
}
