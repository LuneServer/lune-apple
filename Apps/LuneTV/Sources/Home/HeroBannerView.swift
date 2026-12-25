import SwiftUI
import LuneKit
import LuneUI

/// View model for the full-bleed Home Hero Banner.
struct HeroBannerContent: Sendable, Hashable {
    /// Why this title is here (`Continue watching`, `Next up`, `New in Movies`): leads the meta line.
    let reason: String
    let title: String
    let subtitleParts: [String]
    let ratingBadges: [LuneRatingBadgeItem]
    var contentRating: String? = nil
    let technicalPills: [String]
    let isDualAudio: Bool
    let overview: String?
    let backdropPath: String?
    /// Shown upright beside the text when there is no backdrop.
    let posterPath: String?
    let primaryLabel: String
    let primarySystemImage: String
    let playbackRequest: PlaybackLaunchRequest?
    let detailDestination: AppDestination
    /// Watched fraction (0–1) drawn inside the Resume pill; nil when nothing is in progress.
    var resumeProgress: Double? = nil
}

/// Full-bleed `552pt` atmospheric Home Hero with `LuneHeroScrim`, a reason-first tabular
/// metadata strip, and Liquid Glass CTAs — sized so the first Continue Watching
/// shelf sits cleanly below it at scroll offset 0.
struct HeroBannerView: View {
    static let height: CGFloat = 552
    private static let posterPlacement = LuneHeroPicture.PosterPlacement(
        insets: EdgeInsets(top: 96, leading: 0, bottom: 48, trailing: 80)
    )

    let content: HeroBannerContent
    var primaryFocus: FocusState<Bool>.Binding
    var onFocusChange: ((Bool) -> Void)? = nil
    /// The backdrop now on screen, as its cross-fade starts: Home lights the room from it, so the
    /// room changes with the picture.
    var onBackdropShown: ((String) -> Void)? = nil
    let onPrimaryAction: () -> Void
    let onDetailsAction: () -> Void

    @FocusState private var isDetailsFocused: Bool

    private var hasFocus: Bool {
        primaryFocus.wrappedValue || isDetailsFocused
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Full-bleed edge-to-edge backdrop with Obsidian scrim. LuneArtworkImage
            // cross-fades between backdrops when the featured item changes.
            LuneHeroPicture(
                backdropPath: content.backdropPath,
                posterPath: content.posterPath,
                placement: Self.posterPlacement,
                scrim: LuneHeroScrim(leftScrim: .standard, includeTopVignette: true),
                fallbackMarkSize: 96,
                onShown: { onBackdropShown?($0) }
            )
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .luneFadesIntoRoom()

            lockup
                .padding(.horizontal, 80)
                .padding(.top, 88)
                .padding(.bottom, 32)
        }
        .frame(height: Self.height)
        // Artwork stays dark in Light mode too (lune-web's dark hero band); in Dark its foot
        // dissolves into the room.
        .luneCinemaBand(opensIntoRoom: true)
        .focusSection()
        // Up from Continue Watching lands on Play/Resume, not Details. Left to itself, geometric
        // focus routing picks Details because it sits closer to the wide 420pt card's centre.
        .defaultFocus(primaryFocus, true, priority: .userInitiated)
        .onChange(of: hasFocus, initial: true) { _, focused in
            onFocusChange?(focused)
        }
    }

    // Left-aligned editorial lockup
    private var lockup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(content.title)
                .font(LuneFont.heroTitle)
                .tracking(LuneFont.Tracking.heroTitle)
                .foregroundStyle(LuneColor.inkStrong)
                .lineLimit(2)
                .frame(maxWidth: 1020, alignment: .leading)

            // Reason-first tabular meta line ("Continue watching · S1 E2 · 22m left"), then
            // ratings and technical pills (lune-web's stage order).
            HStack(spacing: 12) {
                LuneMetaLine(reason: content.reason, content.subtitleParts)

                if !content.ratingBadges.isEmpty {
                    LuneRatingBadgesView(items: content.ratingBadges)
                }

                if let contentRating = content.contentRating, !contentRating.isEmpty {
                    LuneGlassPill(contentRating)
                }

                ForEach(content.technicalPills, id: \.self) { pill in
                    LuneGlassPill(pill)
                }

                if content.isDualAudio {
                    LuneGlassPill("Dual audio")
                }
            }

            if let overview = content.overview, !overview.isEmpty {
                Text(overview)
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .lineSpacing(4)
                    .lineLimit(2)
                    .frame(maxWidth: 860, alignment: .leading)
            }

            GlassEffectContainer(spacing: 20) {
                HStack(spacing: 20) {
                    LunePrimaryButton(
                        content.primaryLabel,
                        systemImage: content.primarySystemImage,
                        progress: content.resumeProgress
                    ) {
                        onPrimaryAction()
                    }
                    .focused(primaryFocus)

                    LuneSecondaryGlassButton("Details", systemImage: "info.circle", minHeight: 60) {
                        onDetailsAction()
                    }
                    .focused($isDetailsFocused)
                }
            }
            .padding(.top, 6)
        }
    }
}
