import SwiftUI
import LuneUI

/// A request's status as a dot beside words, the same on tvOS and iOS (lune-brand v3, The Dot Plus
/// Words Rule).
///
/// The Live Blue Rule: only `processing` (the downloader is working on it right now) is live, so
/// only its dot is Lunar Blue and pulses. `available` is healthy, `declined` danger, and everything
/// else (requested, pending, approved) idle.
struct RequestStatusLabel: View {
    let status: String

    var body: some View {
        LuneStatusDot(status.capitalized, tone: tone)
    }

    private var tone: LuneStatusDot.Tone {
        switch status.lowercased() {
        case "processing": return .live
        case "available": return .healthy
        case "declined", "failed": return .danger
        default: return .idle
        }
    }
}
