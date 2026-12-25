import SwiftUI
import LuneKit
import LuneUI

/// A request's status as a dot beside words, the same on tvOS and iOS (lune-brand v3, The Dot Plus
/// Words Rule), with what more there is to say on the line below.
///
/// The Live Blue Rule: only what is happening this moment (downloading, being sent) is live, so only
/// its dot is Lunar Blue and pulses.
struct RequestStatusLabel: View {
    let text: RequestStatusText

    #if os(tvOS)
    private static let detailFont = LuneFont.cardSubtitle
    private static let spacing: CGFloat = 8
    #else
    private static let detailFont = Font.subheadline
    private static let spacing: CGFloat = 4
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            LuneStatusDot(text.label, tone: tone)
            if let detail = text.detail {
                Text(detail)
                    .font(Self.detailFont)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var tone: LuneStatusDot.Tone {
        switch text.tone {
        case .live: .live
        case .healthy: .healthy
        case .warning: .warning
        case .danger: .danger
        case .idle: .idle
        }
    }
}
