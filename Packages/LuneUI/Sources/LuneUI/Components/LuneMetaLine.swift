import SwiftUI

/// Dot-separated metadata text (`2026 · 1 Season · 7 Episodes`, `S01E07 · Melzez Door · 23m`),
/// the tvOS twin of lune-web's `MetaLine`. Empty parts are dropped, so a line never starts or ends
/// with a `·` and never shows two in a row. The Home hero and the item and series pages all use it
/// for the plain-text part of their metadata row (ratings and the age-rating pill come before it,
/// technical pills after), so every row reads the same.
///
/// An optional `reason` leads the line (`Continue watching`, `2 new episodes`, `New in Movies`):
/// it says why the title is in front of the viewer, so it is set semibold in primary ink while the
/// rest stays secondary. This replaces the uppercase eyebrow above the title (lune-brand v3: no
/// kickers or eyebrows above headings).
public struct LuneMetaLine: View {
    private let reason: String?
    private let parts: [String]

    public init(reason: String? = nil, _ parts: [String?]) {
        let trimmedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.reason = (trimmedReason?.isEmpty ?? true) ? nil : trimmedReason
        self.parts = parts
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public var body: some View {
        if reason != nil || !parts.isEmpty {
            line
                .font(LuneFont.meta)
                .luneTabular()
                .lineLimit(1)
        }
    }

    private var line: Text {
        let rest = Text(parts.joined(separator: " · ")).foregroundStyle(LuneColor.inkSecondary)
        guard let reason else { return rest }
        let lead = Text(reason).fontWeight(.semibold).foregroundStyle(LuneColor.ink)
        guard !parts.isEmpty else { return lead }
        return Text("\(lead)\(Text(" · ").foregroundStyle(LuneColor.inkSecondary))\(rest)")
    }
}
