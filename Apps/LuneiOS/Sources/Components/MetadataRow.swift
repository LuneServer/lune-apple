import SwiftUI
import LuneKit
import LuneUI

/// Every metadata row reads the same way (hero, item page, series page): ratings first, then the
/// age rating pill (and the edition pill), then one dot-joined `LuneMetaLine`, then technical
/// pills. Plain-text parts are never laid out as separate `Text`s with gaps.
struct MetadataRow: View {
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
            LuneMetaLine(metaParts)
            ForEach(technicalPills, id: \.self) { pill in
                LuneGlassPill(pill)
            }
            if isDualAudio {
                // Lunar Blue is reserved for restrained telemetry such as DUAL audio.
                LuneTelemetryPill("DUAL AUDIO")
            }
        }
    }
}

/// Eyebrow label ("MOVIE", "CONTINUE WATCHING"): neutral ink, never Lunar Blue.
struct EyebrowText: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(LuneFont.pill)
            .tracking(1.2)
            .foregroundStyle(LuneColor.inkSecondary)
            .luneTabular()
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
