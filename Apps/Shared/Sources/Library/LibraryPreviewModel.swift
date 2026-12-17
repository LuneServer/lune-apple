import Foundation
import Observation
import LuneKit
import LuneUI

// MARK: - Entry fields

extension LibraryBrowseEntry {
    var title: String {
        switch self {
        case let .series(s): return s.title
        case let .item(i): return i.title
        }
    }

    var posterURL: String? {
        switch self {
        case let .series(s): return s.posterURL
        case let .item(i): return i.posterURL
        }
    }

    var backdropURL: String? {
        switch self {
        case let .series(s): return s.backdropURL
        case let .item(i): return i.backdropURL
        }
    }

    /// The synopsis the browse DTO already carries, if any.
    var listOverview: String? {
        let raw: String?
        switch self {
        case let .series(s): raw = s.overview
        case let .item(i): raw = i.overview
        }
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    /// Where Select on the poster goes.
    var detailDestination: AppDestination {
        switch self {
        case let .series(s): return .series(libraryID: s.libraryID, title: s.title)
        case let .item(i): return .item(id: i.id)
        }
    }
}

// MARK: - Preview content

/// Everything the library preview (the tvOS band above the wall, the iPad card beside it) shows
/// for one title, built from the browse DTO alone so it can render the moment focus settles.
struct LibraryPreviewContent: Equatable {
    let id: String
    let title: String
    let ratingBadges: [LuneRatingBadgeItem]
    let contentRating: String?
    /// Year · first two genres · runtime or season count, for `LuneMetaLine`.
    let metaParts: [String?]
    let posterURL: String?
    let backdropURL: String?

    init(entry: LibraryBrowseEntry, ratingSources: [RatingSource]) {
        id = entry.id
        title = entry.title
        posterURL = entry.posterURL
        backdropURL = entry.backdropURL
        switch entry {
        case let .item(item):
            ratingBadges = LuneShellFormat.ratingBadges(
                rating: item.rating,
                ratingVotes: item.ratingVotes,
                externalRatings: item.externalRatings,
                activeSources: ratingSources,
                isEpisode: item.kind == "episode"
            )
            contentRating = item.contentRating
            metaParts = [
                item.year.flatMap { $0 > 0 ? String($0) : nil },
                Self.genreLine(item.genres),
                item.durationMS >= 60_000 ? LuneShellFormat.formatDuration(ms: item.durationMS) : nil,
            ]
        case let .series(series):
            ratingBadges = LuneShellFormat.ratingBadges(
                rating: series.rating,
                ratingVotes: series.ratingVotes,
                externalRatings: series.externalRatings,
                activeSources: ratingSources,
                isEpisode: false
            )
            contentRating = series.contentRating
            let seasons: String? = series.seasonCount > 0
                ? (series.seasonCount == 1 ? "1 Season" : "\(series.seasonCount) Seasons")
                : nil
            metaParts = [
                series.year.flatMap { $0 > 0 ? String($0) : nil },
                Self.genreLine(series.genres),
                seasons,
            ]
        }
    }

    private static func genreLine(_ genres: [String]?) -> String? {
        let picked = (genres ?? []).prefix(2)
        return picked.isEmpty ? nil : picked.joined(separator: ", ")
    }
}

// MARK: - Preview model

/// Drives the library preview: which title it shows, its synopsis, and Play/Pause on a poster.
///
/// - Focus (tvOS) or the pointer (iPad) reports every poster it passes; the preview commits a
///   title only once it has rested for `LuneMotion.previewHold`, so a long swipe across the wall
///   doesn't strobe the band.
/// - When the browse DTO has no synopsis, the settled title's detail is fetched once (never per
///   focus change), cached by entry, and cancelled if focus moves on first.
/// - `play(_:)` resumes a film from its saved progress, or a series from its next-up episode.
@MainActor
@Observable
final class LibraryPreviewModel {
    /// The title the preview shows. `nil` until focus first rests on a poster.
    private(set) var settled: LibraryBrowseEntry?
    /// Synopses fetched for titles whose browse DTO had none, keyed by entry ID.
    private(set) var fetchedOverviews: [String: String] = [:]
    /// A series' next-up episode is being looked up for Play/Pause.
    private(set) var isStartingPlayback = false

    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var overviewTask: Task<Void, Never>?
    @ObservationIgnored private var attemptedOverviewIDs: Set<String> = []

    /// Focus (or the pointer) is on `entry`; `nil` when it left the wall. Leaving the wall keeps
    /// the last title showing, so moving up to the filter bar doesn't blank the band.
    func focus(_ entry: LibraryBrowseEntry?, client: LuneClient) {
        settleTask?.cancel()
        guard let entry, entry.id != settled?.id else { return }
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: LuneMotion.previewHold)
            guard !Task.isCancelled else { return }
            self?.commit(entry, client: client)
        }
    }

    /// Shows `entry` at once (the iPad card's first title), without the focus-rest delay.
    func show(_ entry: LibraryBrowseEntry, client: LuneClient) {
        settleTask?.cancel()
        guard entry.id != settled?.id else { return }
        commit(entry, client: client)
    }

    /// Drops the shown title when a reload (new filter or sort) takes it off the wall.
    func retain(in entries: [LibraryBrowseEntry]) {
        guard let settled, !entries.contains(where: { $0.id == settled.id }) else { return }
        settleTask?.cancel()
        overviewTask?.cancel()
        self.settled = nil
    }

    func overview(for entry: LibraryBrowseEntry) -> String? {
        entry.listOverview ?? fetchedOverviews[entry.id]
    }

    private func commit(_ entry: LibraryBrowseEntry, client: LuneClient) {
        settled = entry
        overviewTask?.cancel()
        guard entry.listOverview == nil,
              fetchedOverviews[entry.id] == nil,
              !attemptedOverviewIDs.contains(entry.id) else { return }
        overviewTask = Task { [weak self] in
            await self?.loadOverview(for: entry, client: client)
        }
    }

    private func loadOverview(for entry: LibraryBrowseEntry, client: LuneClient) async {
        let overview: String?
        do {
            switch entry {
            case let .item(item):
                overview = try await client.itemDetail(id: item.id).overview
            case let .series(series):
                overview = try await client.seriesDetail(libraryID: series.libraryID, title: series.title).overview
            }
        } catch {
            // A cancelled fetch may run again when focus next rests here; a failed one may not.
            if !Task.isCancelled { attemptedOverviewIDs.insert(entry.id) }
            return
        }
        attemptedOverviewIDs.insert(entry.id)
        if let overview = overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
            fetchedOverviews[entry.id] = overview
        }
    }

    // MARK: Play

    /// Plays `entry` the way its detail page's Play button would: a film or other item resumes
    /// from saved progress (`startPositionMs: nil`); a series plays its next-up episode (resuming
    /// it, or from the top once watched), else its first episode. If the series can't be resolved,
    /// its page opens instead.
    func play(
        _ entry: LibraryBrowseEntry,
        client: LuneClient,
        router: AppRouter,
        navigate: @MainActor (AppDestination) -> Void
    ) async {
        switch entry {
        case let .item(item):
            router.play(itemID: item.id, title: item.title, startPositionMs: nil)

        case let .series(series):
            guard !isStartingPlayback else { return }
            isStartingPlayback = true
            defer { isStartingPlayback = false }
            // Fetched fresh on every press (one request): progress moves whenever anything is watched.
            guard let detail = try? await client.seriesDetail(libraryID: series.libraryID, title: series.title),
                  let episode = Self.playTarget(in: detail) else {
                navigate(entry.detailDestination)
                return
            }
            router.play(
                itemID: episode.item.id,
                title: "\(detail.title) · \(episode.item.title)",
                startPositionMs: episode.progress?.completed == true ? 0 : episode.progress?.positionMS
            )
        }
    }

    /// The series page's primary episode: next up, else the first regular episode.
    static func playTarget(in detail: SeriesDetailDTO) -> SeriesEpisodeDTO? {
        if let nextUp = detail.nextUp {
            for season in detail.seasons {
                if let episode = season.episodes.first(where: { $0.item.id == nextUp.id }) {
                    return episode
                }
            }
            return SeriesEpisodeDTO(item: nextUp, progress: nil)
        }
        return detail.seasons.first(where: { !$0.isSpecials })?.episodes.first
            ?? detail.seasons.first?.episodes.first
    }
}
