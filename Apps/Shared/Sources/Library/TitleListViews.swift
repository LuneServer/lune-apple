import SwiftUI
import LuneUI

/// The end of a list that loads more as it scrolls. Never focusable: a control that disables or
/// removes itself while loading would drop focus on Apple TV, so there scrolling back tries again.
struct LoadMoreFooter: View {
    let isLoading: Bool
    let failed: Bool
    let retry: () -> Void

    var body: some View {
        Group {
            if failed {
                #if os(tvOS)
                Text("Couldn\u{2019}t load more titles. Go up a few rows and back to try again.")
                    .font(LuneFont.cardSubtitle)
                    .foregroundStyle(LuneColor.inkSecondary)
                #else
                Button("Couldn\u{2019}t load more. Try again", systemImage: "arrow.clockwise", action: retry)
                    .font(.subheadline)
                #endif
            } else {
                ProgressView()
                    .tint(LuneColor.inkSecondary)
                    .opacity(isLoading ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity)
        #if os(tvOS)
        .frame(height: 60)
        .padding(.top, 12)
        #else
        .frame(minHeight: 44)
        #endif
    }
}

extension View {
    /// Titles that no longer match what was chosen stay, dimmed, until the new ones are here.
    func replacingTitles(_ isReplacing: Bool) -> some View {
        opacity(isReplacing ? 0.35 : 1)
            .overlay(alignment: .top) {
                if isReplacing {
                    ProgressView()
                        #if os(tvOS)
                        .padding(.top, 160)
                        #else
                        .controlSize(.large)
                        .padding(.top, 80)
                        #endif
                }
            }
            .animation(.easeOut(duration: 0.15), value: isReplacing)
    }
}
