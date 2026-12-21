import SwiftUI
import LuneKit
import LuneUI

/// Outside the generic band so `LibraryBrowseView` can read it without naming a footer type.
enum LibraryPreviewBandMetrics {
    /// The band's foot, where the wall fades in beneath it.
    static let footFade: CGFloat = 48
}

/// The fixed band above the library wall: the focused poster's title, a meta line with quiet
/// chips, a 3-line synopsis and the remote hint. On tvOS focus is hover, so the preview sits
/// *above* the wall rather than beside it: a left panel would fight the sidebar (a swipe left
/// from column one opens it) and a right panel would cut the 6-column wall to 4.
///
/// Nothing here is focusable — focus can't be in two places. The remote's Play/Pause plays the
/// focused poster instead (`LibraryBrowseView`), and the hint says so.
struct LibraryPreviewBand<Footer: View>: View {
    /// The settled title, or `nil` before focus first rests on the wall.
    let content: LibraryPreviewContent?
    let overview: String?
    /// Shown until a title settles: the library's name and what the wall is showing.
    let restingTitle: String
    let restingMeta: [String?]
    let isStartingPlayback: Bool
    /// The library's filter row, pinned under the copy: always in reach above the wall, and
    /// never left half-hidden under the band when focus lands on the first row of posters.
    @ViewBuilder let footer: () -> Footer

    /// Copy height: title, meta line, three reserved synopsis lines and the hint, with a little air.
    static var height: CGFloat { 290 }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let content {
                    preview(content)
                        .id(content.id)
                        .transition(.opacity)
                } else {
                    resting
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, LuneSpacing.tabRootGridInset) // aligned with the poster grid
            .frame(height: Self.height, alignment: .topLeading)
            .animation(reduceMotion ? nil : LuneMotion.previewCrossfade, value: content?.id)
            .allowsHitTesting(false)

            footer()
        }
        // The room itself, opaque, behind the copy: posters scrolling up under the band never sit
        // beneath the synopsis, yet the band keeps the room's colour. The last stretch fades so
        // the wall slides in softly; only that stretch is masked (composited offscreen).
        .background(alignment: .top) {
            VStack(spacing: 0) {
                LuneAmbientWashSlice()
                LuneAmbientWashSlice()
                    .mask {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    }
                    .frame(height: LibraryPreviewBandMetrics.footFade)
            }
            .ignoresSafeArea(edges: [.top, .horizontal])
            .allowsHitTesting(false)
        }
    }

    private func preview(_ content: LibraryPreviewContent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(content.title)
                .font(LuneFont.heroTitle)
                .tracking(LuneFont.Tracking.heroTitle)
                .foregroundStyle(LuneColor.inkStrong)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: 1320, alignment: .leading)

            HStack(spacing: 14) {
                if !content.ratingBadges.isEmpty {
                    LuneRatingBadgesView(items: content.ratingBadges)
                }
                if let rating = content.contentRating, !rating.isEmpty {
                    LibraryContentRatingChip(text: rating)
                }
                LuneMetaLine(content.metaParts)
            }
            .padding(.top, 14)

            Text(overview ?? " ")
                .font(LuneFont.body)
                .foregroundStyle(LuneColor.inkSecondary)
                .lineSpacing(4)
                .lineLimit(3, reservesSpace: true)
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.top, 16)
                .animation(reduceMotion ? nil : LuneMotion.previewSettle, value: overview)

            hint
                .padding(.top, 18)
        }
        .accessibilityElement(children: .combine)
    }

    private var hint: some View {
        Group {
            if isStartingPlayback {
                Text("Starting…")
            } else {
                Text("\(Image(systemName: "playpause.fill")) Play · Select for details")
            }
        }
        .font(LuneFont.cardSubtitle)
        .foregroundStyle(LuneColor.inkSecondary)
        .accessibilityLabel("Press Play/Pause to play, or Select for details")
    }

    private var resting: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(restingTitle)
                .font(LuneFont.heroTitle)
                .tracking(LuneFont.Tracking.heroTitle)
                .foregroundStyle(LuneColor.inkStrong)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            LuneMetaLine(restingMeta)
        }
        .accessibilityElement(children: .combine)
    }
}
