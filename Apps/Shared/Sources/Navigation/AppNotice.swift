import SwiftUI
import LuneKit
import LuneUI

/// One short line shown for a few seconds over the page ("Couldn't save that. Try again.").
struct AppNotice: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var actionTitle: String?
    /// Runs when the button is pressed. iPhone and iPad only: a notice can't take focus on Apple TV.
    var action: (@MainActor () -> Void)?
    var seconds: Double = 5

    static func == (lhs: AppNotice, rhs: AppNotice) -> Bool { lhs.id == rhs.id }
}

extension AppRouter {
    func showNotice(_ text: String) {
        notice = AppNotice(text: text)
    }

    /// Something the viewer pressed didn't reach the server: what didn't happen, then why.
    func showFailure(_ what: String, _ error: Error) {
        guard let why = error.plainMessage else { return }
        notice = AppNotice(text: "\(what) \(why)")
    }
}

extension View {
    /// Shows `router.notice` at the bottom of this screen. Put it on whatever covers the screen.
    func appNotices(_ router: AppRouter, isActive: Bool = true) -> some View {
        modifier(AppNoticeModifier(router: router, isActive: isActive))
    }
}

private struct AppNoticeModifier: ViewModifier {
    let router: AppRouter
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if os(tvOS)
    private static let font = Font.system(size: 26, weight: .medium)
    private static let insets = EdgeInsets(top: 20, leading: 34, bottom: 20, trailing: 34)
    private static let bottom: CGFloat = 60
    private static let maxWidth: CGFloat = 1100
    #else
    private static let font = Font.subheadline.weight(.medium)
    private static let insets = EdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 18)
    private static let bottom: CGFloat = 64
    private static let maxWidth: CGFloat = 460
    #endif

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if isActive, let notice = router.notice {
                    pill(notice)
                        .padding(.horizontal, 20)
                        .padding(.bottom, Self.bottom)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 12)))
                        .id(notice.id)
                }
            }
            .animation(.easeOut(duration: 0.22), value: router.notice)
            // Again when the sheet that showed it goes, so that it never stays up.
            .task(id: isActive ? router.notice?.id : nil) {
                guard isActive, let notice = router.notice else { return }
                AccessibilityNotification.Announcement(notice.text).post()
                try? await Task.sleep(for: .seconds(notice.seconds))
                guard !Task.isCancelled, router.notice == notice else { return }
                router.notice = nil
            }
    }

    private func pill(_ notice: AppNotice) -> some View {
        HStack(spacing: 16) {
            Text(notice.text)
                .font(Self.font)
                .foregroundStyle(LuneColor.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            #if !os(tvOS)
            if let title = notice.actionTitle, let action = notice.action {
                Button(title) {
                    router.notice = nil
                    action()
                }
                .font(Self.font.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(LuneColor.ink)
                .padding(.leading, 4)
                .contentShape(Rectangle())
            }
            #endif
        }
        .padding(Self.insets)
        .glassEffect(.regular, in: Capsule())
        .frame(maxWidth: Self.maxWidth)
    }
}
