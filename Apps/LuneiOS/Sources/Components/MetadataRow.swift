import SwiftUI
import LuneKit
import LuneUI

/// Every metadata row reads the same way (hero, item page, series page): ratings first, then the
/// age rating pill (and the edition pill), then one dot-joined `LuneMetaLine`, then technical
/// pills. Plain-text parts are never laid out as separate `Text`s with gaps.
struct MetadataRow: View {
    /// Leads the meta line in primary semibold (`Continue watching`); see `LuneMetaLine`.
    var reason: String?
    var ratings: [LuneRatingBadgeItem] = []
    var contentRating: String?
    var edition: String?
    var metaParts: [String?] = []
    var technicalPills: [String] = []
    var isDualAudio = false

    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            if !ratings.isEmpty {
                LuneRatingBadgesView(items: ratings)
            }
            if let contentRating = contentRating?.trimmingCharacters(in: .whitespacesAndNewlines), !contentRating.isEmpty {
                LuneGlassPill(contentRating)
            }
            if let edition = edition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty {
                LuneGlassPill(edition)
            }
            LuneMetaLine(reason: reason, metaParts)
            ForEach(technicalPills, id: \.self) { pill in
                LuneGlassPill(pill)
            }
            if isDualAudio {
                // A static fact about the file: a neutral chip. Lunar Blue marks live activity only.
                LuneGlassPill("DUAL AUDIO")
            }
        }
    }
}

/// A synopsis clamped to a few lines that only offers "More" when the text is actually cut off
/// (measured against an unclamped hidden copy), so a short synopsis is never a dead control.
struct ExpandableSynopsis: View {
    let text: String
    var lineLimit = 4

    @State private var isExpanded = false
    @State private var isTruncated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(LuneFont.body)
                .foregroundStyle(LuneColor.inkSecondary)
                .lineLimit(isExpanded ? nil : lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    // Measure clamped vs. unclamped height to know whether "More" is needed.
                    ViewThatFits(in: .vertical) {
                        Text(text).font(LuneFont.body).hidden()
                            .onAppear { isTruncated = false }
                        Color.clear
                            .onAppear { isTruncated = true }
                    }
                }
            if isTruncated || isExpanded {
                Button(isExpanded ? "Less" : "More") {
                    withAnimation(.easeOut(duration: 0.2)) { isExpanded.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LuneColor.ink)
            }
        }
    }
}
