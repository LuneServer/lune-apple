import SwiftUI
import LuneKit
import LuneUI

/// The iPad preview beside the library wall (lune-brand "Libraries (Preview Beside the Wall)"):
/// whatever the pointer last rested on, with enough to decide from — artwork, rating, synopsis —
/// and Play right there. Only shown with a pointer; with touch alone a tap opens the title.
///
/// An opaque surface card, not glass: it sits on the canvas, not over a picture.
struct LibraryPreviewCard: View {
    let content: LibraryPreviewContent
    let overview: String?
    let isStartingPlayback: Bool
    let onPlay: () -> Void
    let onDetails: () -> Void
    /// The picture now showing, as its cross-fade starts, so the room changes with it.
    var onPictureShown: ((String) -> Void)? = nil

    static let width: CGFloat = 360

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A backdrop leads; a poster-only title shows its poster, top-aligned.
            LuneArtworkImage(
                path: content.backdropURL ?? content.posterURL,
                alignment: content.backdropURL == nil ? .top : .center,
                fallbackMarkSize: 40,
                knownSize: CGSize(width: Self.width, height: Self.width * 9 / 16),
                onShown: { onPictureShown?($0) }
            )
            .frame(width: Self.width, height: Self.width * 9 / 16)
            .clipped()
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                Text(content.title)
                    .font(LuneFont.heroTitle)
                    .tracking(LuneFont.Tracking.heroTitle)
                    .foregroundStyle(LuneColor.inkStrong)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)

                metaRow

                if let overview {
                    Text(overview)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .lineLimit(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }

                HStack(spacing: 10) {
                    Button(action: onPlay) {
                        Label(isStartingPlayback ? "Starting…" : "Play", systemImage: "play.fill")
                    }
                    .buttonStyle(LunePrimaryCTAStyle())
                    .disabled(isStartingPlayback)

                    Button(action: onDetails) {
                        Label("Details", systemImage: "chevron.right")
                            .labelStyle(.titleOnly)
                            .font(.headline)
                            .foregroundStyle(LuneColor.ink)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(LuneColor.tone.opacity(0.1)))
                            .overlay(Capsule().strokeBorder(LuneColor.tone.opacity(0.16), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
            .padding(20)
            .id(content.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : LuneMotion.previewSettle, value: overview)
        }
        .animation(reduceMotion ? nil : LuneMotion.previewCrossfade, value: content.id)
        .frame(width: Self.width, alignment: .topLeading)
        .background(LuneColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: LuneRadius.hero, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: LuneRadius.hero, style: .continuous)
                .strokeBorder(LuneColor.hairline, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview: \(content.title)")
    }

    private var metaRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { metaItems }
            VStack(alignment: .leading, spacing: 8) { metaItems }
        }
    }

    @ViewBuilder
    private var metaItems: some View {
        if !content.ratingBadges.isEmpty {
            LuneRatingBadgesView(items: content.ratingBadges)
        }
        if let rating = content.contentRating, !rating.isEmpty {
            LibraryContentRatingChip(text: rating)
        }
        LuneMetaLine(content.metaParts)
    }
}
