import SwiftUI
import LuneKit
import LuneUI

struct HomeHeroContent: Hashable {
    /// Why this title is here (`Continue watching`, `Next up`, `New in Movies`): leads the meta line.
    let reason: String
    let title: String
    let metaParts: [String]
    let ratings: [LuneRatingBadgeItem]
    let contentRating: String?
    let technicalPills: [String]
    let isDualAudio: Bool
    let overview: String?
    let backdropPath: String?
    /// Shown upright when there is no backdrop.
    let posterPath: String?
    let primaryLabel: String
    let primarySystemImage: String
    let playbackRequest: PlaybackLaunchRequest?
    let detailDestination: AppDestination
    /// Watched fraction (0–1) drawn inside the Resume pill; nil when nothing is in progress.
    var resumeProgress: Double? = nil

    /// From a Continue Watching / Next Up entry: Resume plays from the saved position (nil start
    /// lets the server resume), and the line shows the time left. `reason` overrides the up-next
    /// reason, for an unwatched pick featured in an empty queue.
    init(entry: HomeUpNextItem, sources: [RatingSource], reason: String? = nil) {
        let item = entry.item
        let isEpisode = item.kind == "episode"
        let displayTitle = LuneShellFormat.cardTitle(for: item)
        var parts: [String] = []
        if isEpisode {
            let code = LuneShellFormat.episodeCode(
                season: item.seasonNumber,
                episode: item.episodeNumber,
                absolute: item.absoluteEpisodeNumber
            )
            if let code { parts.append(code) }
            // Skip titles that only repeat the series name or the code (no metadata yet).
            let title = item.title.trimmingCharacters(in: .whitespaces)
            if !title.isEmpty, title != displayTitle, !(code.map { EpisodeCode.isRepeated(by: title, code: $0) } ?? false) {
                parts.append(title)
            }
        } else if let year = item.year, year > 0 {
            parts.append(String(year))
        }
        if let time = LuneShellFormat.formatRemaining(progress: entry.progress, itemDurationMS: item.durationMS)
            ?? LuneShellFormat.formatDuration(ms: item.durationMS) {
            parts.append(time)
        }
        let isResuming = (entry.progress?.positionMS ?? 0) > 0
        self.resumeProgress = DetailFacts.resumeFraction(entry.progress, fallbackDurationMS: item.durationMS)
        self.reason = reason ?? (entry.isNextUp ? "Next up" : "Continue watching")
        self.title = displayTitle
        self.metaParts = parts
        self.ratings = LuneShellFormat.ratingBadges(
            rating: item.rating,
            ratingVotes: item.ratingVotes,
            externalRatings: item.externalRatings,
            activeSources: sources,
            isEpisode: isEpisode
        )
        self.contentRating = item.contentRating
        self.technicalPills = [
            LuneShellFormat.formatResolution(width: item.videoWidth, height: item.videoHeight),
            LuneShellFormat.formatHDR(item.videoHDR),
        ].compactMap { $0 }
        self.isDualAudio = item.dualAudio ?? false
        self.overview = item.overview
        self.backdropPath = item.backdropURL
        self.posterPath = item.posterURL
        self.primaryLabel = isResuming ? "Resume" : "Play"
        self.primarySystemImage = "play.fill"
        self.playbackRequest = PlaybackLaunchRequest(
            itemID: item.id,
            title: item.title,
            startPositionMs: entry.progress?.positionMS
        )
        self.detailDestination = .item(id: item.id)
    }

    /// A highly rated film not yet watched, featured when nothing is in progress.
    init(pick item: MediaItemSummaryDTO, sources: [RatingSource]) {
        self.init(
            entry: HomeUpNextItem(item: item, progress: nil, lastPlayedAt: item.createdAt, isNextUp: false),
            sources: sources,
            reason: HomeFallbackFeature.pickReason
        )
    }

    init(entry: RecentlyAddedEntryDTO, libraryName: String, sources: [RatingSource]) {
        self.reason = "New in \(libraryName)"
        switch entry {
        case let .series(series, _, _, _, _):
            var parts: [String] = []
            if let year = series.year, year > 0 { parts.append(String(year)) }
            if series.seasonCount > 0 {
                parts.append(series.seasonCount == 1 ? "1 season" : "\(series.seasonCount) seasons")
            }
            self.title = series.title
            self.metaParts = parts
            self.ratings = LuneShellFormat.ratingBadges(
                rating: series.rating,
                ratingVotes: series.ratingVotes,
                externalRatings: series.externalRatings,
                activeSources: sources,
                isEpisode: false
            )
            self.contentRating = series.contentRating
            self.technicalPills = [
                LuneShellFormat.formatResolution(width: series.videoWidth, height: series.videoHeight),
                LuneShellFormat.formatHDR(series.videoHDR),
            ].compactMap { $0 }
            self.isDualAudio = series.dualAudio ?? false
            self.overview = series.overview
            self.backdropPath = series.backdropURL
            self.posterPath = series.posterURL
            self.primaryLabel = "Open series"
            self.primarySystemImage = "play.tv"
            self.playbackRequest = nil
            self.detailDestination = .series(libraryID: series.libraryID, title: series.title)
        case let .item(item, _, _):
            var parts: [String] = []
            if item.kind == "episode", let line = LuneShellFormat.recentCardSubtitle(for: item) {
                parts.append(line)
            } else if let year = item.year, year > 0 {
                parts.append(String(year))
            }
            if let duration = LuneShellFormat.formatDuration(ms: item.durationMS) { parts.append(duration) }
            self.title = LuneShellFormat.cardTitle(for: item)
            self.metaParts = parts
            self.ratings = LuneShellFormat.ratingBadges(
                rating: item.rating,
                ratingVotes: item.ratingVotes,
                externalRatings: item.externalRatings,
                activeSources: sources,
                isEpisode: item.kind == "episode"
            )
            self.contentRating = item.contentRating
            self.technicalPills = [
                LuneShellFormat.formatResolution(width: item.videoWidth, height: item.videoHeight),
                LuneShellFormat.formatHDR(item.videoHDR),
            ].compactMap { $0 }
            self.isDualAudio = item.dualAudio ?? false
            self.overview = item.overview
            self.backdropPath = item.backdropURL
            self.posterPath = item.posterURL
            self.primaryLabel = "Play"
            self.primarySystemImage = "play.fill"
            self.playbackRequest = PlaybackLaunchRequest(itemID: item.id, title: item.title)
            self.detailDestination = .item(id: item.id)
        }
    }
}

/// Full-width artwork hero. The band stays dark in Light mode (`.luneCinemaBand()`), so a light
/// scrim never washes the artwork out; the shelves below follow the app appearance.
struct HomeHeroView: View {
    let content: HomeHeroContent
    let onPrimary: () -> Void
    let onDetails: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var isRegular: Bool { sizeClass == .regular }

    var body: some View {
        let height: CGFloat = isRegular ? 520 : 470
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .overlay {
                    LuneHeroPicture(
                        backdropPath: content.backdropPath,
                        posterPath: content.posterPath,
                        placement: isRegular
                            ? .init(insets: EdgeInsets(top: 56, leading: 0, bottom: 72, trailing: 28))
                            : .init(alignment: .center, insets: EdgeInsets(top: 16, leading: 0, bottom: 262, trailing: 0)),
                        fallbackMarkSize: 64
                    )
                }
                .clipped()

            LuneHeroScrim(leftScrim: isRegular ? .standard : .none, includeTopVignette: false)
                .luneFadesIntoRoom()

            VStack(alignment: .leading, spacing: 12) {
                Text(content.title)
                    .font(LuneFont.heroTitle)
                    .tracking(LuneFont.Tracking.heroTitle)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)

                // The reason leads ("Continue watching · S1, E2 · 22m left"), then ratings and
                // technical pills, as on tvOS and lune-web's stage.
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    LuneMetaLine(reason: content.reason, content.metaParts)
                    if !content.ratings.isEmpty {
                        LuneRatingBadgesView(items: content.ratings)
                    }
                    if let contentRating = content.contentRating?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !contentRating.isEmpty {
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
                        .font(.subheadline)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .lineLimit(isRegular ? 3 : 2)
                        .frame(maxWidth: 560, alignment: .leading)
                }

                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button(action: onPrimary) {
                            Label(content.primaryLabel, systemImage: content.primarySystemImage)
                                .frame(minWidth: isRegular ? 140 : 0)
                                .frame(maxWidth: isRegular ? nil : .infinity)
                                .overlay(alignment: .bottom) {
                                    if let fraction = content.resumeProgress {
                                        DetailPillProgress(fraction: fraction)
                                    }
                                }
                        }
                        .buttonStyle(LunePrimaryCTAStyle())

                        if content.playbackRequest != nil {
                            Button(action: onDetails) {
                                Label("Details", systemImage: "info.circle")
                                    .font(.headline)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, isRegular ? 28 : 16)
            .padding(.bottom, 18)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        // In Dark the band's foot dissolves into the room.
        .luneCinemaBand(opensIntoRoom: true)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDetails)
    }
}
