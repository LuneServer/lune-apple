import SwiftUI
import LuneKit
import LuneUI

/// TV / Anime series page: one big picture, then tabs (lune-brand Detail archetype).
///
/// The hero is the full-bleed backdrop with the title sized by its length, a meta line, a
/// three-line synopsis and at most four labelled pills (Play / Resume, Watch Together, Watchlist,
/// More). Below it, one tabbed panel instead of stacked shelves: Episodes (with a season menu at the
/// right of the tabs), Cast & crew, More like this and Details, with empty tabs left out.
/// Focusing an episode previews it in the hero.
public struct SeriesDetailView: View {
    public let libraryID: String
    public let seriesTitle: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var detail: SeriesDetailDTO?
    @State private var similar: SimilarItemsResponse?
    @State private var selectedSeasonNumber: Int?
    @State private var focusedEpisodeID: String?
    @State private var featuredEpisodeID: String?
    @State private var didSetInitialFocus = false
    @State private var isLoading = true
    @State private var loadFailure: DetailLoadFailure?
    @Environment(\.dismiss) private var leave
    @State private var inWatchlist = false
    @State private var isFavorite = false
    @State private var isMutating = false
    @State private var isStartingTogether = false
    @State private var togetherError: String?
    @State private var selectedTab: DetailTab?
    /// Height of the tab strip and its panel, for where the page rests while focus is in the tabs.
    @State private var tabsSectionHeight: CGFloat = 0
    /// The hero backdrop on screen (a previewed episode's or the series'), which lights the room.
    @State private var shownBackdrop: String?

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

    /// The hero's picture: the previewed episode's still, else the series' backdrop.
    private var heroBackdropPath: String? {
        featuredEpisode?.item.backdropURL ?? detail?.backdropURL ?? detail?.posterURL
    }

    /// The picture the hero is about to show: the focused episode's still as soon as focus lands,
    /// before the hero's debounce, so the room has it rendered by the time the hero swaps.
    private var upcomingBackdropPath: String? {
        guard let focused = episode(withID: focusedEpisodeID) else { return heroBackdropPath }
        return focused.item.backdropURL ?? detail?.backdropURL ?? detail?.posterURL
    }

    private var featuredEpisode: SeriesEpisodeDTO? {
        episode(withID: featuredEpisodeID)
    }

    private func episode(withID id: String?) -> SeriesEpisodeDTO? {
        guard let id else { return nil }
        if let match = selectedSeason?.episodes.first(where: { $0.item.id == id }) {
            return match
        }
        guard let detail else { return nil }
        for season in detail.seasons {
            if let match = season.episodes.first(where: { $0.item.id == id }) {
                return match
            }
        }
        return nil
    }

    private var heroEpisode: SeriesEpisodeDTO? {
        featuredEpisode ?? primaryEpisode
    }

    private var heroEpisodeInProgress: Bool {
        guard let progress = heroEpisode?.progress else { return false }
        return progress.positionMS > 0 && !progress.completed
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
            let label = EpisodeCode.unbreakable(code)
            return hasProgress ? "Resume \(label)" : "Play \(label)"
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

    private func availableTabs(_ detail: SeriesDetailDTO) -> [DetailTab] {
        DetailTab.available(
            episodes: !detail.seasons.isEmpty,
            cast: !detail.cast.isEmpty,
            similar: similar.map { !$0.series.isEmpty || !$0.items.isEmpty } ?? false,
            details: !detail.genres.isEmpty || !detail.studios.isEmpty
        )
    }

    public var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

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
        // The hero picture on screen, including a previewed episode's, as it appears, so the room
        // changes with it; the series' backdrop until the hero has shown one.
        .luneAmbientSource(
            shownBackdrop ?? detail.flatMap { $0.backdropURL ?? $0.posterURL },
            upcoming: upcomingBackdropPath,
            immediate: true
        )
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
        let tabs = availableTabs(detail)
        let currentTab = DetailTab.resolved(selectedTab, in: tabs)

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroHeader(detail)
                        .id(DetailScrollAnchor.top)

                    if let currentTab {
                        DetailTabsScrollMarker()

                        VStack(alignment: .leading, spacing: 0) {
                            DetailTabStrip(
                                tabs: tabs,
                                current: currentTab,
                                focus: $defaultFocusTarget,
                                onSelect: { selectedTab = $0 }
                            )
                            .padding(.top, DetailPageMetrics.tabStripTopPadding)

                            tabPanel(currentTab, detail: detail)
                                // Rails are horizontal scroll views, which take any height offered:
                                // held to their own height, the panel measures what it shows.
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 20)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .focusSection()
                        }
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.height
                        } action: { height in
                            tabsSectionHeight = height
                        }

                        DetailPageEndMarker()
                    }
                }
                // No padding past the foot: the page ends at `DetailPageEndMarker`, so focus moving into
                // the panel has nowhere further to scroll it.
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .contentMargins(.all, 0, for: .scrollContent)
            .ignoresSafeArea(edges: [.top, .horizontal])
            .detailPageScrolling(
                focus: defaultFocusTarget,
                sectionHeight: tabsSectionHeight,
                proxy: proxy,
                reduceMotion: reduceMotion
            )
            .onChange(of: defaultFocusTarget) { _, newFocus in
                // Focus selects the tab, as in the player's info panel.
                if case .tab(let tab) = newFocus, tab != selectedTab {
                    selectedTab = tab
                }
            }
        }
    }

    // MARK: - Hero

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
        let backdropPath = heroBackdropPath

        return VStack(alignment: .leading, spacing: 20) {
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
                    .luneDetailTitle(displayTitle)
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

            // Meta line with quiet rating and tech chips
            if let preview {
                episodeMetadataStrip(preview.item)
            } else {
                metadataStrip(detail)
            }

            // Three lines; Select expands it in place.
            if let overview = displayOverview, !overview.isEmpty {
                ExpandableSynopsisButton(text: overview)
            }

            actionBar(detail)
                .padding(.top, 12)

            if let togetherError {
                Text(togetherError)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(LuneColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: DetailPageMetrics.heroCopyMaxWidth, alignment: .leading)
        .padding(.horizontal, DetailPageMetrics.gutter)
        .padding(.bottom, 24)
        .padding(.top, 180)
        .frame(maxWidth: .infinity, minHeight: DetailPageMetrics.heroMinHeight, alignment: .bottomLeading)
        .background(alignment: .top) {
            LuneArtworkImage(
                path: backdropPath,
                contentMode: .fill,
                alignment: .top,
                fallbackMarkSize: 80,
                onShown: { shownBackdrop = $0 }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(LuneHeroScrim(leftScrim: .soft, includeTopVignette: true))
            .luneFadesIntoRoom()
        }
        .clipped()
        // Artwork stays dark in Light mode too (lune-web's dark header band); in Dark its foot
        // dissolves into the room.
        .luneCinemaBand(opensIntoRoom: true)
        .focusSection()
        // Coming back up from the tabs always lands on Play, which also scrolls the hero back in.
        .defaultFocus($defaultFocusTarget, .play, priority: .userInitiated)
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
                LuneGlassPill("Dual audio")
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

            // The watched count reads as part of the line, not as one more chip.
            LuneMetaLine(
                [detail.year.flatMap { $0 > 0 ? String($0) : nil }]
                    + seasonEpisodeSummary(detail)
                    + [detail.episodeCount > 0 && detail.watchedCount > 0 ? "\(detail.watchedCount)/\(detail.episodeCount) watched" : nil]
            )

            if detail.dualAudio == true {
                LuneGlassPill("Dual audio")
            }
        }
    }

    private func seasonEpisodeSummary(_ detail: SeriesDetailDTO) -> [String?] {
        let sLabel = detail.seasonCount == 1 ? "1 season" : "\(detail.seasonCount) seasons"
        let eLabel = detail.episodeCount == 1 ? "1 episode" : "\(detail.episodeCount) episodes"
        return [detail.seasonCount > 0 ? sLabel : nil, detail.episodeCount > 0 ? eLabel : nil]
    }

    // MARK: - Action Row

    /// At most four labelled pills: Play / Resume, Watch Together, Watchlist, More. Everything else
    /// (Start Over, Favourite, Mark Series Watched) lives in More.
    private func actionBar(_ detail: SeriesDetailDTO) -> some View {
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 20) {
                if let ep = heroEpisode {
                    LunePrimaryButton(
                        primaryPlayTitle,
                        systemImage: "play.fill",
                        progress: DetailFacts.resumeFraction(ep.progress, fallbackDurationMS: ep.item.durationMS)
                    ) {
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
                        LuneSecondaryGlassButton(
                            isStartingTogether ? "Opening the room…" : "Watch Together",
                            systemImage: "person.2",
                            minHeight: 60
                        ) {
                            startWatchTogether(detail: detail, episode: ep)
                        }
                        .focused($defaultFocusTarget, equals: .together)
                        .glassEffectID("series-together", in: actionNamespace)
                    }
                }

                if detail.representativeItemID != nil {
                    LuneSecondaryGlassButton(
                        "Watchlist",
                        systemImage: inWatchlist ? "bookmark.fill" : "bookmark",
                        isActive: inWatchlist,
                        minHeight: 60
                    ) {
                        Task { await toggleWatchlist(detail) }
                    }
                    .accessibilityLabel(inWatchlist ? "Remove from Watchlist" : "Add to Watchlist")
                    .focused($defaultFocusTarget, equals: .watchlist)
                    .glassEffectID("series-watchlist", in: actionNamespace)
                }

                moreMenu(detail)
                    .focused($defaultFocusTarget, equals: .more)
                    .glassEffectID("series-more", in: actionNamespace)
            }
        }
    }

    private func moreMenu(_ detail: SeriesDetailDTO) -> some View {
        LuneGlassMenu("More", systemImage: "ellipsis", minHeight: 60) {
            if let ep = heroEpisode, heroEpisodeInProgress {
                Button {
                    router.play(
                        itemID: ep.item.id,
                        title: "\(detail.title) · \(ep.item.title)",
                        startPositionMs: 0
                    )
                } label: {
                    Label("Start over", systemImage: "arrow.counterclockwise")
                }
            }

            if detail.representativeItemID != nil {
                Button {
                    Task { await toggleFavorite(detail) }
                } label: {
                    Label(
                        isFavorite ? "Remove from Favorites" : "Add to Favorites",
                        systemImage: isFavorite ? "heart.fill" : "heart"
                    )
                }
            }

            Button {
                Task { await toggleSeriesWatched(detail, seasonNumber: nil, completed: !allWatched) }
            } label: {
                Label(
                    allWatched ? "Mark series unwatched" : "Mark series watched",
                    systemImage: allWatched ? "checkmark.circle.fill" : "checkmark.circle"
                )
            }
        }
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

    // MARK: - Tabs

    @ViewBuilder
    private func tabPanel(_ tab: DetailTab, detail: SeriesDetailDTO) -> some View {
        switch tab {
        case .episodes:
            // The season picker heads the Episodes panel, in its own focus section: beside the tabs
            // it sat past Cast & crew, and swiping right towards it selected another tab, which
            // removed it.
            VStack(alignment: .leading, spacing: 8) {
                seasonMenu(detail)
                    .padding(.horizontal, DetailPageMetrics.gutter)
                    .focusSection()
                episodesPanel(detail)
            }
        case .cast:
            CastShelfView(title: nil, people: detail.cast)
        case .similar:
            if let similar {
                similarShelf(similar)
            }
        case .details:
            DetailLinkPillsRow(genres: detail.genres, studios: detail.studios)
        case .chapters:
            EmptyView()
        }
    }

    private func seasonName(_ season: SeriesSeasonDTO) -> String {
        season.isSpecials ? "Specials" : "Season \(season.seasonNumber)"
    }

    /// Season picker heading the Episodes panel: the seasons, then Mark Season Watched for the one shown.
    private func seasonMenu(_ detail: SeriesDetailDTO) -> some View {
        LuneGlassMenu(selectedSeason.map(seasonName) ?? "Season", showChevron: true) {
            ForEach(detail.seasons) { season in
                Button {
                    selectedSeasonNumber = season.seasonNumber
                    focusedEpisodeID = nil
                    featuredEpisodeID = nil
                } label: {
                    if season.seasonNumber == selectedSeason?.seasonNumber {
                        Label(seasonName(season), systemImage: "checkmark")
                    } else {
                        Text(seasonName(season))
                    }
                }
            }

            if let currentSeason = selectedSeason {
                Divider()
                Button {
                    Task {
                        await toggleSeriesWatched(
                            detail,
                            seasonNumber: currentSeason.seasonNumber,
                            completed: !selectedSeasonAllWatched
                        )
                    }
                } label: {
                    Label(
                        selectedSeasonAllWatched ? "Mark season unwatched" : "Mark season watched",
                        systemImage: selectedSeasonAllWatched ? "checkmark.circle.fill" : "checkmark.circle"
                    )
                }
            }
        }
    }

    /// The selected season's episodes as 16:9 cards: progress on the still, watched ones dimmed, the
    /// next one tagged "Up next". Focusing a card previews it in the hero.
    @ViewBuilder
    private func episodesPanel(_ detail: SeriesDetailDTO) -> some View {
        if let currentSeason = selectedSeason {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 36) {
                    ForEach(currentSeason.episodes) { episode in
                        DetailEpisodeNavCard(
                            episode: episode,
                            fallbackBackdropPath: detail.backdropURL ?? detail.posterURL,
                            isCurrentEpisode: false,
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
                            },
                            tag: episode.item.id == detail.nextUp?.id ? "Up next" : nil
                        )
                    }
                }
                .padding(.horizontal, DetailPageMetrics.gutter)
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
    }

    private func similarShelf(_ similar: SimilarItemsResponse) -> some View {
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
            .padding(.horizontal, DetailPageMetrics.gutter)
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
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
        // On the canvas, content is an opaque surface; glass is for controls over pictures.
        LuneSurfaceCard(padding: 40) {
            VStack(spacing: 20) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(LuneColor.warning)
                Text(loadFailure?.heading ?? "Couldn’t load this title")
                    .font(LuneFont.sectionTitle)
                    .foregroundStyle(LuneColor.ink)
                    .multilineTextAlignment(.center)
                Text(loadFailure?.message ?? PlainMessages.somethingWrong)
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .multilineTextAlignment(.center)
                if loadFailure?.isFinal == true {
                    LunePrimaryButton("Go back", systemImage: "chevron.left") {
                        leave()
                    }
                } else {
                    LunePrimaryButton("Try again", systemImage: "arrow.clockwise") {
                        Task { await loadData() }
                    }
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
        loadFailure = nil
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
            loadFailure = DetailLoadFailure(error, title: seriesTitle)
            isLoading = false
        }
    }

    private func toggleWatchlist(_ detail: SeriesDetailDTO) async {
        guard let repID = detail.representativeItemID else { return }
        guard !isMutating else { return }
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
        } catch {
            router.showFailure(target ? "Couldn’t add this to your watchlist." : "Couldn’t remove this from your watchlist.", error)
        }
    }

    private func toggleFavorite(_ detail: SeriesDetailDTO) async {
        guard let repID = detail.representativeItemID else { return }
        guard !isMutating else { return }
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
        } catch {
            router.showFailure(target ? "Couldn’t add this to your favorites." : "Couldn’t remove this from your favorites.", error)
        }
    }

    private func toggleSeriesWatched(_ detail: SeriesDetailDTO, seasonNumber: Int?, completed: Bool) async {
        guard !isMutating else { return }
        isMutating = true
        defer { isMutating = false }
        do {
            _ = try await session.client.markSeriesWatched(
                libraryID: detail.libraryID,
                title: detail.title,
                seasonNumber: seasonNumber,
                completed: completed
            )
            // The epoch bump reloads this page (and Home) through `.task(id:)`.
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(completed ? "Couldn’t mark this as watched." : "Couldn’t mark this as unwatched.", error)
        }
    }

    private func toggleEpisodeWatched(_ episode: SeriesEpisodeDTO) async {
        guard !isMutating else { return }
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
            // The epoch bump reloads this page (and Home) through `.task(id:)`.
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(episode.progress?.completed == true ? "Couldn’t mark this as unwatched." : "Couldn’t mark this as watched.", error)
        }
    }
}
