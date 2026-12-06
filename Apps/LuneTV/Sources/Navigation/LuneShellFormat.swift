import Foundation
import LuneKit
import LuneUI

/// Shared formatting and presentation helpers for the Lune tvOS app shell.
enum LuneShellFormat {
    static func libraryIcon(for kind: String) -> String {
        switch kind.lowercased() {
        case "movies":
            return "film"
        case "shows":
            return "tv"
        case "anime":
            return "sparkles"
        case "music":
            return "music.note"
        default:
            return "folder"
        }
    }

    static func formatDuration(ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        let totalMinutes = Int(ms / 60_000)
        if totalMinutes < 1 {
            let seconds = max(1, Int(ms / 1_000))
            return "\(seconds)s"
        }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    /// "42m left" for a partly watched item, from its saved progress (the progress duration wins,
    /// the item's runtime is the fallback). `nil` when nothing has been watched yet.
    static func formatRemaining(progress: ProgressDTO?, itemDurationMS: Int64) -> String? {
        guard let progress, progress.positionMS > 0, !progress.completed else { return nil }
        let total = progress.durationMS > 0 ? progress.durationMS : itemDurationMS
        guard total > progress.positionMS, let left = formatDuration(ms: total - progress.positionMS) else { return nil }
        return "\(left) left"
    }

    static func formatResolution(width: Int?, height: Int?) -> String? {
        let w = width ?? 0
        let h = height ?? 0
        guard w > 0 || h > 0 else { return nil }
        if w >= 3800 || h >= 2100 { return "4K" }
        if w >= 2500 || h >= 1400 { return "1440p" }
        if w >= 1900 || h >= 1000 { return "1080p" }
        if w >= 1200 || h >= 700 { return "720p" }
        if h > 0 { return "\(h)p" }
        return nil
    }

    static func formatHDR(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if lower == "sdr" || lower == "none" { return nil }
        if lower.contains("dovi") || lower.contains("dolby") { return "DV" }
        if lower.contains("hdr10+") { return "HDR10+" }
        if lower.contains("hdr") { return "HDR" }
        if lower.contains("hlg") { return "HLG" }
        return raw.uppercased()
    }

    static func episodeCode(season: Int?, episode: Int?, absolute: Int? = nil) -> String? {
        if let season, let episode {
            return String(format: "S%02dE%02d", season, episode)
        }
        if let episode {
            return String(format: "E%02d", episode)
        }
        if let absolute {
            return String(format: "EP %02d", absolute)
        }
        return nil
    }

    static func cardSubtitle(for item: MediaItemSummaryDTO) -> String? {
        var parts: [String] = []
        if item.kind == "episode", let code = episodeCode(
            season: item.seasonNumber,
            episode: item.episodeNumber,
            absolute: item.absoluteEpisodeNumber
        ) {
            parts.append(code)
        } else if let year = item.year, year > 0 {
            parts.append(String(year))
        }
        if let duration = formatDuration(ms: item.durationMS) {
            parts.append(duration)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Poster card title: an episode shows its series' name (its own title goes in the subtitle).
    static func cardTitle(for item: MediaItemSummaryDTO) -> String {
        if item.kind == "episode", let series = item.seriesTitle, !series.isEmpty { return series }
        return item.title
    }

    /// Recently Added subtitle: a lone new episode reads "S01E05 · Title" (just the code when the
    /// title is only a placeholder copy of it); other items use `cardSubtitle(for:)`.
    static func recentCardSubtitle(for item: MediaItemSummaryDTO) -> String? {
        guard item.kind == "episode", let code = episodeCode(
            season: item.seasonNumber,
            episode: item.episodeNumber,
            absolute: item.absoluteEpisodeNumber
        ) else {
            return cardSubtitle(for: item)
        }
        let title = item.title.trimmingCharacters(in: .whitespaces)
        if title.isEmpty || title.uppercased() == code { return code }
        return "\(code) · \(title)"
    }

    /// Recently Added subtitle for a batch of new episodes of a series.
    static func newEpisodesSubtitle(count: Int) -> String {
        count == 1 ? "1 New Episode" : "\(count) New Episodes"
    }

    static func cardSubtitle(for series: SeriesSummaryDTO) -> String? {
        var parts: [String] = []
        if let year = series.year, year > 0 {
            parts.append(String(year))
        }
        if series.seasonCount > 1 {
            parts.append("\(series.seasonCount) Seasons")
        } else if series.episodeCount > 0 {
            parts.append(series.episodeCount == 1 ? "1 Episode" : "\(series.episodeCount) Episodes")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The one score a poster badge shows: the first source of the effective rating rule
    /// (`RatingSource.effectiveSources`): selected sources with a value, else an eligible TMDB fallback.
    /// TMDB is always labelled ("TMDB 7.4") because it may stand in for a source the user did not pick.
    static func posterRating(
        rating: Double?,
        ratingVotes: Int?,
        externalRatings: ExternalRatingsDTO?,
        activeSources: [RatingSource],
        isEpisode: Bool
    ) -> (text: String?, systemImage: String?) {
        guard let badge = ratingBadges(
            rating: rating,
            ratingVotes: ratingVotes,
            externalRatings: externalRatings,
            activeSources: activeSources,
            isEpisode: isEpisode
        ).first else { return (nil, nil) }
        switch badge.kind {
        case .imdb: return ("IMDb \(badge.value)", nil)
        case .rtCritic: return ("RT \(badge.value)", nil)
        case .rtAudience: return ("Aud \(badge.value)", nil)
        case .metacritic: return ("MC \(badge.value)", nil)
        case .tmdb: return ("TMDB \(badge.value)", nil)
        }
    }

    static func posterBadges(
        for item: MediaItemSummaryDTO,
        enabled: [PosterBadge]?,
        sources: [RatingSource]
    ) -> [LunePosterBadgeItem] {
        guard let enabled, !enabled.isEmpty else { return [] }
        let score = posterRating(
            rating: item.rating,
            ratingVotes: item.ratingVotes,
            externalRatings: item.externalRatings,
            activeSources: sources,
            isEpisode: item.kind == "episode"
        )
        return LunePosterBadgeItem.build(
            enabledBadges: enabled.map(\.rawValue),
            resolution: formatResolution(width: item.videoWidth, height: item.videoHeight),
            hdrFormat: formatHDR(item.videoHDR),
            isDualAudio: item.dualAudio ?? false,
            seasonCount: nil,
            ratingText: score.text,
            ratingSystemImage: score.systemImage
        )
    }

    static func posterBadges(
        for series: SeriesSummaryDTO,
        enabled: [PosterBadge]?,
        sources: [RatingSource]
    ) -> [LunePosterBadgeItem] {
        guard let enabled, !enabled.isEmpty else { return [] }
        let score = posterRating(
            rating: series.rating,
            ratingVotes: series.ratingVotes,
            externalRatings: series.externalRatings,
            activeSources: sources,
            isEpisode: false
        )
        return LunePosterBadgeItem.build(
            enabledBadges: enabled.map(\.rawValue),
            resolution: formatResolution(width: series.videoWidth, height: series.videoHeight),
            hdrFormat: formatHDR(series.videoHDR),
            isDualAudio: series.dualAudio ?? false,
            seasonCount: series.seasonCount,
            ratingText: score.text,
            ratingSystemImage: score.systemImage
        )
    }

    static func badgeDisplayName(_ badge: PosterBadge) -> String {
        switch badge {
        case .resolution: return "Resolution (4K / 1080p)"
        case .hdr: return "HDR / Dolby Vision"
        case .dualAudio: return "Dual Audio"
        case .seasons: return "Season Count"
        case .rating: return "Rating"
        }
    }

    /// Rating badges for a title under the effective rating rule (`RatingSource.effectiveSources`):
    /// every selected source with a value in the user's order, else an eligible TMDB fallback
    /// (vote count unknown or at least 50, or 10 for episodes), else nothing.
    static func ratingBadges(
        rating: Double?,
        ratingVotes: Int?,
        externalRatings: ExternalRatingsDTO?,
        activeSources: [RatingSource],
        isEpisode: Bool
    ) -> [LuneRatingBadgeItem] {
        let sources = RatingSource.effectiveSources(
            selected: activeSources,
            rating: rating,
            ratingVotes: ratingVotes,
            externalRatings: externalRatings,
            isEpisode: isEpisode
        )
        var out: [LuneRatingBadgeItem] = []
        for source in sources {
            switch source {
            case .imdb:
                if let imdb = externalRatings?.imdb, imdb > 0 {
                    out.append(LuneRatingBadgeItem(id: "imdb", kind: .imdb, value: String(format: "%.1f", imdb)))
                }
            case .rtCritic:
                if let score = externalRatings?.rtCritic, score > 0 {
                    out.append(LuneRatingBadgeItem(id: "rt_critic", kind: .rtCritic(fresh: score >= 60), value: "\(score)%"))
                }
            case .rtAudience:
                if let score = externalRatings?.rtAudience, score > 0 {
                    out.append(LuneRatingBadgeItem(id: "rt_audience", kind: .rtAudience(positive: score >= 60), value: "\(score)%"))
                }
            case .metacritic:
                if let score = externalRatings?.metacritic, score > 0 {
                    out.append(LuneRatingBadgeItem(id: "metacritic", kind: .metacritic(score: score), value: "\(score)"))
                }
            case .tmdb:
                if let tmdb = rating, tmdb > 0 {
                    out.append(LuneRatingBadgeItem(id: "tmdb", kind: .tmdb, value: String(format: "%.1f", tmdb)))
                }
            }
        }
        return out
    }

    static func formatCountdown(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
