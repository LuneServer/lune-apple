import SwiftUI
import LuneKit
import LuneUI

/// View model for the full-bleed Home Hero Banner.
struct HeroBannerContent: Sendable, Hashable {
    let eyebrow: String
    let title: String
    let subtitleParts: [String]
    let ratingBadges: [LuneRatingBadgeItem]
    var contentRating: String? = nil
    let technicalPills: [String]
    let isDualAudio: Bool
    let overview: String?
    let backdropPath: String?
    let primaryLabel: String
    let primarySystemImage: String
    let playbackRequest: PlaybackLaunchRequest?
    let detailDestination: AppDestination
}

/// Full-bleed `~680pt` atmospheric Home Hero with `LuneHeroScrim`, telemetry eyebrow,
/// tabular metadata strip, and Liquid Glass CTAs.
struct HeroBannerView: View {
    let content: HeroBannerContent
    var primaryFocus: FocusState<Bool>.Binding
    let onPrimaryAction: () -> Void
    let onDetailsAction: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Full-bleed edge-to-edge backdrop with Obsidian scrim. LuneArtworkImage
            // cross-fades between backdrops when the featured item changes.
            LuneArtworkImage(
                path: content.backdropPath,
                contentMode: .fill,
                alignment: .top,
                fallbackMarkSize: 96
            )
            .frame(maxWidth: .infinity)
            .frame(height: 680)
            .clipped()
            .overlay(LuneHeroScrim(includeLeftScrim: true, includeTopVignette: true))

            lockup
                .padding(.horizontal, 80)
                .padding(.top, 140)
                .padding(.bottom, 52)
        }
        .frame(height: 680)
        .focusSection()
    }

    // Left-aligned editorial lockup
    private var lockup: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(content.eyebrow.uppercased())
                .font(.system(size: 18, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(LuneColor.inkSecondary)

            Text(content.title)
                .font(LuneFont.heroTitle)
                .tracking(LuneFont.Tracking.heroTitle)
                .foregroundStyle(LuneColor.inkStrong)
                .lineLimit(2)
                .frame(maxWidth: 1020, alignment: .leading)

            // Tabular metadata strip + ratings + technical pills
            HStack(spacing: 12) {
                if !content.ratingBadges.isEmpty {
                    LuneRatingBadgesView(items: content.ratingBadges)
                }

                if let contentRating = content.contentRating, !contentRating.isEmpty {
                    LuneGlassPill(contentRating)
                }

                if !content.subtitleParts.isEmpty {
                    Text(content.subtitleParts.joined(separator: " · "))
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(LuneColor.inkSecondary)
                        .luneTabular()
                }

                ForEach(content.technicalPills, id: \.self) { pill in
                    LuneGlassPill(pill)
                }

                if content.isDualAudio {
                    LuneTelemetryPill("DUAL AUDIO")
                }
            }

            if let overview = content.overview, !overview.isEmpty {
                Text(overview)
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .lineSpacing(5)
                    .lineLimit(2)
                    .frame(maxWidth: 860, alignment: .leading)
            }

            GlassEffectContainer(spacing: 20) {
                HStack(spacing: 20) {
                    LunePrimaryButton(content.primaryLabel, systemImage: content.primarySystemImage) {
                        onPrimaryAction()
                    }
                    .focused(primaryFocus)

                    LuneSecondaryGlassButton("Details", systemImage: "info.circle", minHeight: 60) {
                        onDetailsAction()
                    }
                }
            }
            .padding(.top, 10)
        }
    }
}
