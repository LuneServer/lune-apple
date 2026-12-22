import SwiftUI
import LuneKit
import LuneUI

/// Series page: one big picture, then tabs (lune-brand Detail archetype). The cinema-dark hero
/// holds the title, metadata row, a three-line synopsis and Play / Resume of the next-up episode,
/// Watchlist and More. Below it, one tabbed panel: Episodes (with a season menu), Cast & crew, More
/// like this and Details, with empty tabs left out. Same data rules as the tvOS page.
struct SeriesDetailView: View {
    let libraryID: String
    let seriesTitle: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var detail: SeriesDetailDTO?
    @State private var similar: SimilarItemsResponse?
    @State private var selectedSeasonNumber: Int?
    @State private var isLoading = true
    @State private var loadFailure: DetailLoadFailure?
    @State private var inWatchlist = false
    @State private var isFavorite = false
    @State private var isMutating = false
    @State private var selectedTab: DetailTab?

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    private var selectedSeason: SeriesSeasonDTO? {
        guard let detail else { return nil }
        if let number = selectedSeasonNumber, let match = detail.seasons.first(where: { $0.seasonNumber == number }) {
            return match
        }
        return detail.seasons.first(where: { !$0.isSpecials }) ?? detail.seasons.first
    }

    /// The server's next-up episode, else the first regular episode.
    private var primaryEpisode: SeriesEpisodeDTO? {
        guard let detail else { return nil }
        if let nextUp = detail.nextUp {
            for season in detail.seasons {
                if let episode = season.episodes.first(where: { $0.item.id == nextUp.id }) {
                    return episode
                }
            }
            return SeriesEpisodeDTO(item: nextUp, progress: nil)
        }
        return detail.seasons.first(where: { !$0.isSpecials })?.episodes.first ?? detail.seasons.first?.episodes.first
    }

    private var primaryPlayTitle: String {
        guard let episode = primaryEpisode else { return "Play" }
        let code = DetailFormatting.episodeCode(
            season: episode.item.seasonNumber,
            episode: episode.item.episodeNumber,
            absolute: episode.item.absoluteEpisodeNumber
        )
        let hasProgress = (episode.progress?.positionMS ?? 0) > 0 && episode.progress?.completed != true
        let verb = hasProgress ? "Resume" : "Play"
        return code.map { "\(verb) \(EpisodeCode.unbreakable($0))" } ?? verb
    }

    private var allWatched: Bool {
        guard let detail, detail.episodeCount > 0 else { return false }
        return detail.watchedCount >= detail.episodeCount
    }

    private var selectedSeasonAllWatched: Bool {
        guard let season = selectedSeason, !season.episodes.isEmpty else { return false }
        return season.episodes.allSatisfy { $0.progress?.completed == true }
    }

    var body: some View {
        Group {
            if let detail {
                content(detail)
            } else if isLoading {
                LoadingStateView(message: "Loading \(seriesTitle)…")
            } else {
                MessageStateView(
                    title: loadFailure?.heading ?? "Couldn’t load this title",
                    message: loadFailure?.message ?? PlainMessages.somethingWrong,
                    systemImage: "exclamationmark.triangle",
                    actionTitle: loadFailure?.isFinal == true ? nil : "Try again"
                ) {
                    Task { await loadData() }
                }
            }
        }
        .background { LuneAmbientBackground().ignoresSafeArea() }
        .luneAmbientSource(detail.flatMap { $0.backdropURL ?? $0.posterURL })
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(libraryID)::\(seriesTitle)::\(router.libraryRefreshEpoch)") {
            await loadData()
        }
    }

    private func availableTabs(_ detail: SeriesDetailDTO) -> [DetailTab] {
        DetailTab.available(
            episodes: !detail.seasons.isEmpty,
            cast: !detail.cast.isEmpty,
            similar: similar.map { !$0.series.isEmpty || !$0.items.isEmpty } ?? false,
            details: !detail.genres.isEmpty || !detail.studios.isEmpty
        )
    }

    private func content(_ detail: SeriesDetailDTO) -> some View {
        let tabs = availableTabs(detail)
        let currentTab = DetailTab.resolved(selectedTab, in: tabs)

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero(detail)

                if let currentTab {
                    VStack(alignment: .leading, spacing: 20) {
                        tabBar(tabs: tabs, current: currentTab, detail: detail)
                        tabPanel(currentTab, detail: detail)
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
    }

    /// The tab switch, with the season menu at its right on iPad and under it on iPhone.
    @ViewBuilder
    private func tabBar(tabs: [DetailTab], current: DetailTab, detail: SeriesDetailDTO) -> some View {
        let picker = DetailTabPicker(
            tabs: tabs,
            selection: Binding(get: { current }, set: { selectedTab = $0 })
        )
        let showsSeasonMenu = current == .episodes && !detail.seasons.isEmpty

        Group {
            if layout.isRegular {
                HStack(spacing: 12) {
                    picker
                    Spacer(minLength: 0)
                    if showsSeasonMenu { seasonMenu(detail) }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    picker
                    if showsSeasonMenu { seasonMenu(detail) }
                }
            }
        }
        .padding(.horizontal, layout.horizontalInset)
    }

    @ViewBuilder
    private func tabPanel(_ tab: DetailTab, detail: SeriesDetailDTO) -> some View {
        switch tab {
        case .episodes:
            episodesPanel(detail)
        case .cast:
            CastShelf(people: detail.cast, showsTitle: false)
        case .similar:
            if let similar {
                DetailShelf {
                    ForEach(similar.series) { series in
                        SeriesPosterButton(series: series, width: layout.posterWidth)
                    }
                    ForEach(similar.items) { item in
                        ItemPosterButton(item: item, width: layout.posterWidth)
                    }
                }
            }
        case .details:
            DetailPillLinks(genres: detail.genres, studios: detail.studios)
        case .chapters:
            EmptyView()
        }
    }

    private func hero(_ detail: SeriesDetailDTO) -> some View {
        DetailHeroBand(backdropPath: detail.backdropURL, posterPath: detail.posterURL, fallbackTitle: detail.title) {
            DetailTitle(title: detail.title, originalTitle: detail.originalTitle)

            MetadataRow(
                ratings: LuneShellFormat.ratingBadges(
                    rating: detail.rating,
                    ratingVotes: detail.ratingVotes,
                    externalRatings: detail.externalRatings,
                    activeSources: session.activeRatingSources,
                    isEpisode: false
                ),
                contentRating: detail.contentRating,
                metaParts: [
                    detail.year.flatMap { $0 > 0 ? String($0) : nil },
                    detail.seasonCount > 0 ? (detail.seasonCount == 1 ? "1 season" : "\(detail.seasonCount) seasons") : nil,
                    detail.episodeCount > 0 ? (detail.episodeCount == 1 ? "1 episode" : "\(detail.episodeCount) episodes") : nil,
                    detail.episodeCount > 0 && detail.watchedCount > 0 ? "\(detail.watchedCount)/\(detail.episodeCount) watched" : nil,
                ],
                isDualAudio: detail.dualAudio == true
            )

            if let overview = detail.overview, !overview.isEmpty {
                ExpandableSynopsis(text: overview, lineLimit: 3)
            }

            actions(detail)
                .padding(.top, 4)
        }
    }

    /// Play / Resume the next episode (progress inside the white pill), Watchlist and More (Start
    /// Over, Favourite, Mark Series Watched).
    private func actions(_ detail: SeriesDetailDTO) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if let episode = primaryEpisode {
                    Button {
                        play(episode, in: detail)
                    } label: {
                        Label(primaryPlayTitle, systemImage: "play.fill")
                            .luneTabular()
                            .lineLimit(1)
                            .frame(maxWidth: layout.isRegular ? nil : .infinity)
                            .frame(minWidth: layout.isRegular ? 180 : 0)
                            .overlay(alignment: .bottom) {
                                if let fraction = DetailFacts.resumeFraction(episode.progress, fallbackDurationMS: episode.item.durationMS) {
                                    DetailPillProgress(fraction: fraction)
                                }
                            }
                    }
                    .buttonStyle(LunePrimaryCTAStyle())
                }

                if detail.representativeItemID != nil {
                    Button {
                        Task { await toggleWatchlist(detail) }
                    } label: {
                        Label("Watchlist", systemImage: inWatchlist ? "bookmark.fill" : "bookmark")
                            .font(.headline)
                            .foregroundStyle(inWatchlist ? LuneColor.inkStrong : LuneColor.ink)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .accessibilityLabel(inWatchlist ? "Remove from Watchlist" : "Add to Watchlist")
                }

                moreMenu(detail)
            }
        }
        .disabled(isMutating)
    }

    private func moreMenu(_ detail: SeriesDetailDTO) -> some View {
        Menu {
            if let episode = primaryEpisode,
               (episode.progress?.positionMS ?? 0) > 0, episode.progress?.completed != true {
                Button("Start over", systemImage: "arrow.counterclockwise") {
                    router.play(itemID: episode.item.id, title: "\(detail.title) · \(episode.item.title)", startPositionMs: 0)
                }
            }

            if detail.representativeItemID != nil {
                Button(
                    isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: isFavorite ? "heart.fill" : "heart"
                ) {
                    Task { await toggleFavorite(detail) }
                }
            }

            Button(
                allWatched ? "Mark series unwatched" : "Mark series watched",
                systemImage: allWatched ? "checkmark.circle.fill" : "checkmark.circle"
            ) {
                Task { await markWatched(detail, seasonNumber: nil, completed: !allWatched) }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .font(.headline)
                .foregroundStyle(LuneColor.ink)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .accessibilityLabel("More")
    }

    // MARK: - Episodes

    /// Season picker for the tab bar: the seasons, then Mark Season Watched for the one shown.
    private func seasonMenu(_ detail: SeriesDetailDTO) -> some View {
        Menu {
            Picker("Season", selection: Binding(
                get: { selectedSeason?.seasonNumber },
                set: { selectedSeasonNumber = $0 }
            )) {
                ForEach(detail.seasons) { season in
                    Text(seasonName(season)).tag(Optional(season.seasonNumber))
                }
            }

            if let season = selectedSeason {
                Divider()
                Button(
                    selectedSeasonAllWatched ? "Mark season unwatched" : "Mark season watched",
                    systemImage: selectedSeasonAllWatched ? "checkmark.circle.fill" : "checkmark.circle"
                ) {
                    Task { await markWatched(detail, seasonNumber: season.seasonNumber, completed: !selectedSeasonAllWatched) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedSeason.map(seasonName) ?? "Season")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(LuneColor.ink)
        }
        .buttonStyle(.glass)
        .disabled(isMutating)
    }

    /// The selected season's episodes: progress on the still, watched ones dimmed, the next one
    /// tagged "Up next". One column on iPhone, two or more on iPad.
    @ViewBuilder
    private func episodesPanel(_ detail: SeriesDetailDTO) -> some View {
        if let season = selectedSeason {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: layout.isRegular ? 440 : 300), spacing: 24, alignment: .top)],
                alignment: .leading,
                spacing: 16
            ) {
                ForEach(season.episodes) { episode in
                    EpisodeRow(
                        episode: episode,
                        fallbackArtwork: detail.backdropURL ?? detail.posterURL,
                        isNextUp: episode.item.id == detail.nextUp?.id
                    ) {
                        play(episode, in: detail)
                    }
                    .contextMenu {
                        Button("Episode details", systemImage: "info.circle") {
                            navigate(.item(id: episode.item.id))
                        }
                        Button("Play from the beginning", systemImage: "arrow.counterclockwise") {
                            router.play(itemID: episode.item.id, title: "\(detail.title) · \(episode.item.title)", startPositionMs: 0)
                        }
                        Button(
                            episode.progress?.completed == true ? "Mark unwatched" : "Mark watched",
                            systemImage: episode.progress?.completed == true ? "circle" : "checkmark.circle"
                        ) {
                            Task { await toggleEpisodeWatched(episode) }
                        }
                    }
                }
            }
            .padding(.horizontal, layout.horizontalInset)
        }
    }

    private func seasonName(_ season: SeriesSeasonDTO) -> String {
        season.isSpecials ? "Specials" : "Season \(season.seasonNumber)"
    }

    private func play(_ episode: SeriesEpisodeDTO, in detail: SeriesDetailDTO) {
        let start = episode.progress?.completed == true ? 0 : episode.progress?.positionMS
        router.play(itemID: episode.item.id, title: "\(detail.title) · \(episode.item.title)", startPositionMs: start)
    }

    // MARK: - Data & Mutations

    private func loadData() async {
        if detail == nil { isLoading = true }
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

            if similar == nil,
               let representativeID = loaded.representativeItemID ?? loaded.nextUp?.id ?? loaded.seasons.first?.episodes.first?.item.id {
                similar = try? await session.client.similarItems(id: representativeID, limit: 12)
            }
        } catch {
            guard !error.isCancellation else { return }
            loadFailure = DetailLoadFailure(error, title: seriesTitle)
            isLoading = false
        }
    }

    private func toggleWatchlist(_ detail: SeriesDetailDTO) async {
        guard let representativeID = detail.representativeItemID else { return }
        isMutating = true
        defer { isMutating = false }
        let target = !inWatchlist
        do {
            if target {
                _ = try await session.client.addToWatchlist(itemID: representativeID)
            } else {
                try await session.client.removeFromWatchlist(itemID: representativeID)
            }
            inWatchlist = target
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(target ? "Couldn’t add this to your watchlist." : "Couldn’t remove this from your watchlist.", error)
        }
    }

    private func toggleFavorite(_ detail: SeriesDetailDTO) async {
        guard let representativeID = detail.representativeItemID else { return }
        isMutating = true
        defer { isMutating = false }
        let target = !isFavorite
        do {
            if target {
                _ = try await session.client.addToFavorites(itemID: representativeID)
            } else {
                try await session.client.removeFromFavorites(itemID: representativeID)
            }
            isFavorite = target
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(target ? "Couldn’t add this to your favorites." : "Couldn’t remove this from your favorites.", error)
        }
    }

    private func markWatched(_ detail: SeriesDetailDTO, seasonNumber: Int?, completed: Bool) async {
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
        } catch {
            router.showFailure(completed ? "Couldn’t mark this as watched." : "Couldn’t mark this as unwatched.", error)
        }
    }

    private func toggleEpisodeWatched(_ episode: SeriesEpisodeDTO) async {
        isMutating = true
        defer { isMutating = false }
        do {
            if episode.progress?.completed == true {
                try await session.client.clearProgress(itemID: episode.item.id)
            } else {
                _ = try await session.client.updateProgress(itemID: episode.item.id, positionMS: episode.item.durationMS, completed: true)
            }
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(episode.progress?.completed == true ? "Couldn’t mark this as unwatched." : "Couldn’t mark this as watched.", error)
        }
    }
}

/// One episode: still on the left (progress, watched check, "Up next" tag; dimmed once watched),
/// code · runtime, title and overview.
private struct EpisodeRow: View {
    let episode: SeriesEpisodeDTO
    let fallbackArtwork: String?
    let isNextUp: Bool
    let onPlay: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var isWatched: Bool {
        episode.progress?.completed == true
    }

    private var hasArtwork: Bool {
        let path = episode.item.backdropURL ?? episode.item.posterURL ?? fallbackArtwork
        return !(path ?? "").isEmpty
    }

    private var progress: Double? {
        guard let progress = episode.progress, !progress.completed, progress.positionMS > 0 else { return nil }
        let duration = progress.durationMS > 0 ? progress.durationMS : episode.item.durationMS
        guard duration > 0 else { return nil }
        return Double(progress.positionMS) / Double(duration)
    }

    var body: some View {
        let width: CGFloat = sizeClass == .regular ? 220 : 150
        Button(action: onPlay) {
            HStack(alignment: .top, spacing: 12) {
                LuneArtworkImage(
                    path: episode.item.backdropURL ?? episode.item.posterURL ?? fallbackArtwork,
                    alignment: .center,
                    fallbackMonogram: episode.item.title,
                    fallbackMarkSize: 24,
                    knownSize: CGSize(width: width, height: width * 9 / 16)
                )
                .frame(width: width, height: width * 9 / 16)
                .overlay {
                    // Only over artwork: on the text fallback the glyph would sit on the title.
                    if hasArtwork {
                        Image(systemName: "play.fill")
                            .font(.title3)
                            .foregroundStyle(LuneColor.onMedia)
                            .shadow(color: .black.opacity(0.5), radius: 6)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress {
                        CardProgressBar(value: progress).padding(6)
                    }
                }
                .opacity(isWatched ? 0.55 : 1)
                .overlay(alignment: .topLeading) {
                    if isNextUp {
                        LunePosterBadge("Up next").padding(LunePosterBadge.inset)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isWatched {
                        LunePosterWatchedBadge().padding(LunePosterBadge.inset)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        [
                            DetailFormatting.shortEpisodeCode(
                                episode: episode.item.episodeNumber,
                                absolute: episode.item.absoluteEpisodeNumber
                            ),
                            DetailFormatting.durationLabel(ms: episode.item.durationMS),
                        ]
                        .compactMap { $0 }
                        .joined(separator: " · ")
                    )
                    .luneTabular()
                    .font(LuneFont.cardSubtitle)
                    .foregroundStyle(LuneColor.inkSecondary)

                    Text(episode.item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isWatched ? LuneColor.inkSecondary : LuneColor.ink)
                        .lineLimit(2)

                    if let overview = episode.item.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.footnote)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .lineLimit(sizeClass == .regular ? 3 : 2)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Plays the episode")
    }
}
