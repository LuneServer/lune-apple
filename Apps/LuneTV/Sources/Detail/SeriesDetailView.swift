import SwiftUI
import LuneKit
import LuneUI

/// Full-bleed TV / Anime Series Detail screen with atmospheric backdrop, Liquid Glass action bar,
/// season picker, horizontal 16:9 episode shelf, clickable genres/studios, cast shelf, and similar titles.
public struct SeriesDetailView: View {
    public let libraryID: String
    public let seriesTitle: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together

    @State private var detail: SeriesDetailDTO?
    @State private var similar: SimilarItemsResponse?
    @State private var selectedSeasonNumber: Int?
    @State private var focusedEpisodeID: String?
    @State private var featuredEpisodeID: String?
    @State private var didSetInitialFocus = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var inWatchlist = false
    @State private var isFavorite = false
    @State private var isMutating = false
    @State private var isStartingTogether = false
    @State private var togetherError: String?

    private enum DetailFocusTarget: Hashable {
        case play
    }

    @FocusState private var defaultFocusTarget: DetailFocusTarget?
    @Namespace private var actionNamespace

    public init(libraryID: String, seriesTitle: String) {
        self.libraryID = libraryID
        self.seriesTitle = seriesTitle
    }

    private var enabledPosterBadges: [String] {
        session.currentUser?.preferences.posterBadges?.map(\.rawValue) ?? []
    }

    private var selectedSeason: SeriesSeasonDTO? {
        guard let detail else { return nil }
        if let num = selectedSeasonNumber,
           let match = detail.seasons.first(where: { $0.seasonNumber == num }) {
            return match
        }
        return detail.seasons.first(where: { !$0.isSpecials }) ?? detail.seasons.first
    }

    private var primaryEpisode: SeriesEpisodeDTO? {
        guard let detail else { return nil }
        if let nextUp = detail.nextUp {
            for season in detail.seasons {
                if let ep = season.episodes.first(where: { $0.item.id == nextUp.id }) {
                    return ep
                }
            }
            return SeriesEpisodeDTO(item: nextUp, progress: nil)
        }
        return detail.seasons.first(where: { !$0.isSpecials })?.episodes.first
            ?? detail.seasons.first?.episodes.first
    }

    private var featuredEpisode: SeriesEpisodeDTO? {
        guard let featuredEpisodeID else { return nil }
        if let match = selectedSeason?.episodes.first(where: { $0.item.id == featuredEpisodeID }) {
            return match
        }
        guard let detail else { return nil }
        for season in detail.seasons {
            if let match = season.episodes.first(where: { $0.item.id == featuredEpisodeID }) {
                return match
            }
        }
        return nil
    }

    private var heroEpisode: SeriesEpisodeDTO? {
        featuredEpisode ?? primaryEpisode
    }

    private var primaryPlayTitle: String {
        guard let ep = heroEpisode else { return "Play" }
        let code = DetailFormatting.episodeCode(
            season: ep.item.seasonNumber,
            episode: ep.item.episodeNumber,
            absolute: ep.item.absoluteEpisodeNumber
        )
        let hasProgress = (ep.progress?.positionMS ?? 0) > 0 && ep.progress?.completed != true
        if let code {
            return hasProgress ? "Resume \(code)" : "Play \(code)"
        }
        return hasProgress ? "Resume" : "Play"
    }

    private var allWatched: Bool {
        guard let detail, detail.episodeCount > 0 else { return false }
        return detail.watchedCount >= detail.episodeCount
    }

    private var selectedSeasonAllWatched: Bool {
        guard let season = selectedSeason, !season.episodes.isEmpty else { return false }
        return season.episodes.allSatisfy { $0.progress?.completed == true }
    }

    public var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if let detail {
                detailContent(detail)
                    .defaultFocus($defaultFocusTarget, .play)
                    .onAppear {
                        if !didSetInitialFocus {
                            didSetInitialFocus = true
                            defaultFocusTarget = .play
                        }
                    }
            } else if isLoading {
                loadingState
            } else {
                errorState
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: focusedEpisodeID) {
            // Debounce so sweeping across the season shelf doesn't flicker the hero.
            guard let targetID = focusedEpisodeID, targetID != featuredEpisodeID else { return }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            featuredEpisodeID = targetID
        }
        .task(id: "\(libraryID)::\(seriesTitle)::\(router.libraryRefreshEpoch)") {
            await loadData()
        }
    }

    private func detailContent(_ detail: SeriesDetailDTO) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 56) {
                heroHeader(detail)

                if !detail.seasons.isEmpty {
                    seasonAndEpisodesSection(detail)
                }

                if !detail.genres.isEmpty || !detail.studios.isEmpty {
                    genresAndStudiosSection(detail)
                }

                if !detail.cast.isEmpty {
                    CastShelfView(people: detail.cast)
                }

                if let similar, (!similar.series.isEmpty || !similar.items.isEmpty) {
                    similarShelf(similar)
                }
            }
            .padding(.bottom, 96)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .contentMargins(.all, 0, for: .scrollContent)
        .ignoresSafeArea(edges: [.top, .horizontal])
    }

    private func heroHeader(_ detail: SeriesDetailDTO) -> some View {
        let preview = featuredEpisode
        // While an episode is previewed its title takes the heading, so the line above says which
        // series and episode it is. The series itself needs no label: no kicker above headings.
        let episodeContext: String? = preview.map { preview in
            let code = DetailFormatting.episodeCode(
                season: preview.item.seasonNumber,
                episode: preview.item.episodeNumber,
                absolute: preview.item.absoluteEpisodeNumber
            )
            return [code, detail.title].compactMap { $0 }.joined(separator: " · ")
        }
        let displayTitle = preview?.item.title ?? detail.title
        let displayOriginalTitle = preview == nil ? detail.originalTitle : preview?.item.originalTitle
        let displayOverview = (preview?.item.overview?.isEmpty == false)
            ? preview?.item.overview
            : detail.overview
        let backdropPath = preview?.item.backdropURL ?? detail.backdropURL ?? detail.posterURL

        return HStack(alignment: .bottom, spacing: 48) {
            LuneArtworkImage(path: detail.posterURL, alignment: .top, fallbackMarkSize: 56)
                .frame(width: 260, height: 390)
                .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.55), radius: 28, y: 14)

            VStack(alignment: .leading, spacing: 18) {
                if let episodeContext {
                    Text(episodeContext)
                        .font(LuneFont.meta)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .luneTabular()
                        .lineLimit(1)
                }

                // Title + optional originalTitle
                VStack(alignment: .leading, spacing: 6) {
                    Text(displayTitle)
                        .font(LuneFont.heroTitle)
                        .tracking(LuneFont.Tracking.heroTitle)
                        .foregroundStyle(LuneColor.ink)
                        .lineLimit(2)

                    if let original = displayOriginalTitle,
                       !original.isEmpty,
                       original.caseInsensitiveCompare(displayTitle) != .orderedSame {
                        Text(original)
                            .font(.system(size: 24, weight: .regular))
                            .foregroundStyle(LuneColor.inkSecondary)
                            .lineLimit(1)
                    }
                }

                // Tabular metadata strip
                if let preview {
                    episodeMetadataStrip(preview.item)
                } else {
                    metadataStrip(detail)
                }

                // 3-line inline expandable Liquid Glass synopsis
                if let overview = displayOverview, !overview.isEmpty {
                    ExpandableSynopsisButton(text: overview)
                }

                // Liquid Glass Action Bar
                actionBar(detail)
                    .padding(.top, 8)

                if let togetherError {
                    Text(togetherError)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(LuneColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 80)
        .padding(.bottom, 40)
        .padding(.top, 180)
        .frame(maxWidth: .infinity, minHeight: 760, alignment: .bottomLeading)
        .background(alignment: .top) {
            LuneArtworkImage(
                path: backdropPath,
                contentMode: .fill,
                alignment: .top,
                fallbackMarkSize: 80
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(LuneHeroScrim(leftScrim: .soft, includeTopVignette: true))
        }
        .clipped()
        // Artwork stays dark in Light mode too (lune-web's dark header band).
        .luneCinemaBand()
        .focusSection()
    }

    private func episodeMetadataStrip(_ item: MediaItemSummaryDTO) -> some View {
        HStack(alignment: .center, spacing: 12) {
            let badges = LuneShellFormat.ratingBadges(
                rating: item.rating,
                ratingVotes: item.ratingVotes,
                externalRatings: item.externalRatings,
                activeSources: session.activeRatingSources,
                isEpisode: item.kind == "episode"
            )
            if !badges.isEmpty {
                LuneRatingBadgesView(items: badges)
            }

            if let contentRating = item.contentRating, !contentRating.isEmpty {
                LuneGlassPill(contentRating)
            }

            LuneMetaLine([
                item.year.flatMap { $0 > 0 ? String($0) : nil },
                DetailFormatting.durationLabel(ms: item.durationMS),
            ])

            if let res = DetailFormatting.resolutionLabel(width: item.videoWidth, height: item.videoHeight) {
                LuneGlassPill(res)
            }

            if let hdr = DetailFormatting.hdrLabel(item.videoHDR) {
                LuneGlassPill(hdr)
            }

            if let ch = DetailFormatting.audioChannelsLabel(item.audioChannels) {
                LuneGlassPill(ch)
            }

            if item.dualAudio == true {
                LuneGlassPill("DUAL AUDIO")
            }
        }
    }

    private func metadataStrip(_ detail: SeriesDetailDTO) -> some View {
        HStack(alignment: .center, spacing: 12) {
            let badges = LuneShellFormat.ratingBadges(
                rating: detail.rating,
                ratingVotes: detail.ratingVotes,
                externalRatings: detail.externalRatings,
                activeSources: session.activeRatingSources,
                isEpisode: false
            )
            if !badges.isEmpty {
                LuneRatingBadgesView(items: badges)
            }

            if let contentRating = detail.contentRating, !contentRating.isEmpty {
                LuneGlassPill(contentRating)
            }

            LuneMetaLine([detail.year.flatMap { $0 > 0 ? String($0) : nil }] + seasonEpisodeSummary(detail))

            if detail.episodeCount > 0 {
                LuneGlassPill("\(detail.watchedCount)/\(detail.episodeCount) Watched")
            }

            if detail.dualAudio == true {
                LuneGlassPill("DUAL AUDIO")
            }
        }
    }

    private func seasonEpisodeSummary(_ detail: SeriesDetailDTO) -> [String?] {
        let sLabel = detail.seasonCount == 1 ? "1 Season" : "\(detail.seasonCount) Seasons"
        let eLabel = detail.episodeCount == 1 ? "1 Episode" : "\(detail.episodeCount) Episodes"
        return [detail.seasonCount > 0 ? sLabel : nil, detail.episodeCount > 0 ? eLabel : nil]
    }

    private func actionBar(_ detail: SeriesDetailDTO) -> some View {
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 20) {
                if let ep = heroEpisode {
                    LunePrimaryButton(primaryPlayTitle, systemImage: "play.fill") {
                        let startMS = (ep.progress?.completed == true) ? 0 : ep.progress?.positionMS
                        router.play(
                            itemID: ep.item.id,
                            title: "\(detail.title) · \(ep.item.title)",
                            startPositionMs: startMS
                        )
                    }
                    .focused($defaultFocusTarget, equals: .play)
                    .glassEffectID("series-play", in: actionNamespace)

                    if session.systemInfo?.watchTogetherEnabled == true {
                        LuneIconGlassButton(
                            systemImage: isStartingTogether ? "ellipsis" : "person.2",
                            accessibilityLabel: "Watch Together"
                        ) {
                            startWatchTogether(detail: detail, episode: ep)
                        }
                        .disabled(isStartingTogether)
                        .glassEffectID("series-together", in: actionNamespace)
                    }
                }

                if detail.representativeItemID != nil {
                    LuneIconGlassButton(
                        systemImage: inWatchlist ? "bookmark.fill" : "bookmark",
                        accessibilityLabel: inWatchlist ? "Remove from Watchlist" : "Add to Watchlist",
                        tintColor: inWatchlist ? LuneColor.tone.opacity(0.18) : nil,
                        foregroundColor: inWatchlist ? LuneColor.inkStrong : LuneColor.ink
                    ) {
                        Task { await toggleWatchlist(detail) }
                    }
                    .glassEffectID("series-watchlist", in: actionNamespace)

                    LuneIconGlassButton(
                        systemImage: isFavorite ? "heart.fill" : "heart",
                        accessibilityLabel: isFavorite ? "Remove from Favorites" : "Add to Favorites",
                        tintColor: isFavorite ? LuneColor.danger.opacity(0.24) : nil,
                        foregroundColor: isFavorite ? LuneColor.danger : LuneColor.ink
                    ) {
                        Task { await toggleFavorite(detail) }
                    }
                    .glassEffectID("series-favorite", in: actionNamespace)
                }

                LuneIconGlassButton(
                    systemImage: allWatched ? "checkmark.circle.fill" : "checkmark.circle",
                    accessibilityLabel: allWatched ? "Mark Series Unwatched" : "Mark Series Watched",
                    tintColor: allWatched ? LuneColor.tone.opacity(0.18) : nil,
                    foregroundColor: allWatched ? LuneColor.inkStrong : LuneColor.ink
                ) {
                    Task { await toggleSeriesWatched(detail, seasonNumber: nil, completed: !allWatched) }
                }
                .glassEffectID("series-watched", in: actionNamespace)
            }
        }
        .disabled(isMutating)
    }

    private func startWatchTogether(detail: SeriesDetailDTO, episode: SeriesEpisodeDTO) {
        guard !isStartingTogether else { return }
        isStartingTogether = true
        togetherError = nil
        let startMS: Int64 = (episode.progress?.completed == true) ? 0 : (episode.progress?.positionMS ?? 0)
        Task {
            defer { isStartingTogether = false }
            do {
                _ = try await together.create(itemID: episode.item.id, positionMS: startMS)
                router.play(
                    itemID: episode.item.id,
                    title: "\(detail.title) · \(episode.item.title)",
                    startPositionMs: startMS
                )
            } catch {
                togetherError = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t start Watch Together. Try again.")
            }
        }
    }

    private func seasonAndEpisodesSection(_ detail: SeriesDetailDTO) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            // Season picker + Mark Season Watched
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 22) {
                    HStack(spacing: 22) {
                        ForEach(detail.seasons) { season in
                            let label = season.isSpecials ? "Specials" : "Season \(season.seasonNumber)"
                            let isSelected = selectedSeason?.seasonNumber == season.seasonNumber
                            LuneSecondaryGlassButton(label, isActive: isSelected) {
                                selectedSeasonNumber = season.seasonNumber
                                focusedEpisodeID = nil
                                featuredEpisodeID = nil
                            }
                        }

                        if let currentSeason = selectedSeason {
                            LuneSecondaryGlassButton(
                                selectedSeasonAllWatched ? "Mark Season Unwatched" : "Mark Season Watched",
                                systemImage: selectedSeasonAllWatched ? "checkmark.circle.fill" : "checkmark.circle"
                            ) {
                                Task {
                                    await toggleSeriesWatched(
                                        detail,
                                        seasonNumber: currentSeason.seasonNumber,
                                        completed: !selectedSeasonAllWatched
                                    )
                                }
                            }
                            .padding(.leading, 12)
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 14)
                }
            }
            .scrollClipDisabled()
            .focusSection()

            // Horizontal 16:9 Episodes shelf
            if let currentSeason = selectedSeason {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 36) {
                        ForEach(currentSeason.episodes) { episode in
                            DetailEpisodeNavCard(
                                episode: episode,
                                fallbackBackdropPath: detail.backdropURL ?? detail.posterURL,
                                isCurrentEpisode: featuredEpisode?.item.id == episode.item.id,
                                onPlay: {
                                    let startMS = (episode.progress?.completed == true) ? 0 : episode.progress?.positionMS
                                    router.play(
                                        itemID: episode.item.id,
                                        title: "\(detail.title) · \(episode.item.title)",
                                        startPositionMs: startMS
                                    )
                                },
                                onStartOver: {
                                    router.play(
                                        itemID: episode.item.id,
                                        title: "\(detail.title) · \(episode.item.title)",
                                        startPositionMs: 0
                                    )
                                },
                                onToggleWatched: {
                                    Task { await toggleEpisodeWatched(episode) }
                                },
                                onFocusChange: { focused in
                                    if focused {
                                        focusedEpisodeID = episode.item.id
                                    } else if focusedEpisodeID == episode.item.id {
                                        focusedEpisodeID = nil
                                    }
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 20)
                }
                .scrollClipDisabled()
                .focusSection()
            }
        }
    }

    private func genresAndStudiosSection(_ detail: SeriesDetailDTO) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Genres & Studios")
                .font(LuneFont.sectionTitle)
                .tracking(LuneFont.Tracking.sectionTitle)
                .foregroundStyle(LuneColor.ink)
                .padding(.horizontal, 80)

            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 22) {
                    HStack(spacing: 22) {
                        ForEach(detail.genres, id: \.self) { genre in
                            DiscoverGlassPillLink(kind: .genre, value: genre)
                        }
                        ForEach(detail.studios, id: \.self) { studio in
                            DiscoverGlassPillLink(kind: .studio, value: studio, systemImage: "building.2")
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 14)
                }
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    private func similarShelf(_ similar: SimilarItemsResponse) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("More Like This")
                .font(LuneFont.sectionTitle)
                .tracking(LuneFont.Tracking.sectionTitle)
                .foregroundStyle(LuneColor.ink)
                .padding(.horizontal, 80)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 36) {
                    ForEach(similar.series) { show in
                        let score = LuneShellFormat.posterRating(
                            rating: show.rating,
                            ratingVotes: show.ratingVotes,
                            externalRatings: show.externalRatings,
                            activeSources: session.activeRatingSources,
                            isEpisode: false
                        )
                        let badges = LunePosterBadgeItem.build(
                            enabledBadges: enabledPosterBadges,
                            resolution: DetailFormatting.resolutionLabel(width: show.videoWidth, height: show.videoHeight),
                            hdrFormat: DetailFormatting.hdrLabel(show.videoHDR),
                            isDualAudio: show.dualAudio == true,
                            seasonCount: show.seasonCount,
                            rating: score
                        )
                        let subtitle = [
                            show.year.map(String.init),
                            show.episodeCount > 0 ? "\(show.episodeCount) eps" : nil
                        ].compactMap { $0 }.joined(separator: " · ")

                        DetailPosterNavCard(
                            destination: .series(libraryID: show.libraryID, title: show.title),
                            title: show.title,
                            subtitle: subtitle.isEmpty ? nil : subtitle,
                            artworkPath: show.posterURL,
                            badges: badges
                        )
                    }

                    ForEach(similar.items) { item in
                        let score = LuneShellFormat.posterRating(
                            rating: item.rating,
                            ratingVotes: item.ratingVotes,
                            externalRatings: item.externalRatings,
                            activeSources: session.activeRatingSources,
                            isEpisode: item.kind == "episode"
                        )
                        let badges = LunePosterBadgeItem.build(
                            enabledBadges: enabledPosterBadges,
                            resolution: DetailFormatting.resolutionLabel(width: item.videoWidth, height: item.videoHeight),
                            hdrFormat: DetailFormatting.hdrLabel(item.videoHDR),
                            isDualAudio: item.dualAudio == true,
                            rating: score
                        )
                        let subtitle = [
                            item.year.map(String.init),
                            DetailFormatting.durationLabel(ms: item.durationMS)
                        ].compactMap { $0 }.joined(separator: " · ")

                        DetailPosterNavCard(
                            destination: .item(id: item.id),
                            title: item.title,
                            subtitle: subtitle.isEmpty ? nil : subtitle,
                            artworkPath: item.posterURL,
                            badges: badges
                        )
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    private var loadingState: some View {
        VStack(spacing: 20) {
            ProgressView()
                .tint(LuneColor.ink)
            Text("Loading series…")
                .font(LuneFont.cardSubtitle)
                .foregroundStyle(LuneColor.inkSecondary)
        }
    }

    private var errorState: some View {
        LuneGlassCard(cornerRadius: LuneRadius.lg, padding: 40) {
            VStack(spacing: 20) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(LuneColor.warning)
                Text(errorMessage ?? "Unable to load series.")
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.ink)
                    .multilineTextAlignment(.center)
                LunePrimaryButton("Retry", systemImage: "arrow.clockwise") {
                    Task { await loadData() }
                }
            }
        }
        .frame(maxWidth: 680)
    }

    // MARK: - Data & Mutations

    private func loadData() async {
        if detail == nil {
            isLoading = true
        }
        errorMessage = nil
        do {
            let loaded = try await session.client.seriesDetail(libraryID: libraryID, title: seriesTitle)
            detail = loaded
            inWatchlist = loaded.inWatchlist
            isFavorite = loaded.isFavorite
            if selectedSeasonNumber == nil {
                if let nextSeason = loaded.nextUp?.seasonNumber,
                   loaded.seasons.contains(where: { $0.seasonNumber == nextSeason }) {
                    selectedSeasonNumber = nextSeason
                } else {
                    selectedSeasonNumber = loaded.seasons.first(where: { !$0.isSpecials })?.seasonNumber
                        ?? loaded.seasons.first?.seasonNumber
                }
            }
            isLoading = false

            if let repID = loaded.representativeItemID
                ?? loaded.nextUp?.id
                ?? loaded.seasons.first?.episodes.first?.item.id {
                similar = try? await session.client.similarItems(id: repID, limit: 12)
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func toggleWatchlist(_ detail: SeriesDetailDTO) async {
        guard let repID = detail.representativeItemID else { return }
        isMutating = true
        defer { isMutating = false }
        let target = !inWatchlist
        do {
            if target {
                _ = try await session.client.addToWatchlist(itemID: repID)
            } else {
                try await session.client.removeFromWatchlist(itemID: repID)
            }
            inWatchlist = target
            router.notifyLibraryMutation()
        } catch {}
    }

    private func toggleFavorite(_ detail: SeriesDetailDTO) async {
        guard let repID = detail.representativeItemID else { return }
        isMutating = true
        defer { isMutating = false }
        let target = !isFavorite
        do {
            if target {
                _ = try await session.client.addToFavorites(itemID: repID)
            } else {
                try await session.client.removeFromFavorites(itemID: repID)
            }
            isFavorite = target
            router.notifyLibraryMutation()
        } catch {}
    }

    private func toggleSeriesWatched(_ detail: SeriesDetailDTO, seasonNumber: Int?, completed: Bool) async {
        isMutating = true
        defer { isMutating = false }
        do {
            _ = try await session.client.markSeriesWatched(
                libraryID: detail.libraryID,
                title: detail.title,
                seasonNumber: seasonNumber,
                completed: completed
            )
            router.notifyLibraryMutation()
            await loadData()
        } catch {}
    }

    private func toggleEpisodeWatched(_ episode: SeriesEpisodeDTO) async {
        isMutating = true
        defer { isMutating = false }
        let isWatched = episode.progress?.completed == true
        do {
            if isWatched {
                try await session.client.clearProgress(itemID: episode.item.id)
            } else {
                _ = try await session.client.updateProgress(
                    itemID: episode.item.id,
                    positionMS: episode.item.durationMS,
                    completed: true
                )
            }
            router.notifyLibraryMutation()
            await loadData()
        } catch {}
    }
}
