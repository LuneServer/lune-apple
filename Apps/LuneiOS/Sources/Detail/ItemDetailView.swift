import SwiftUI
import LuneKit
import LuneUI

/// Film / episode page: one big picture, then tabs (lune-brand Detail archetype). The cinema-dark
/// hero holds the title, metadata row, a three-line synopsis and three actions: Play / Resume,
/// Watchlist and More (Start Over, Version, Favourite, Mark watched, Audio & Subtitles, Media
/// Info). Below it, one tabbed panel: Episodes, Chapters, Cast & crew, More like this and Details,
/// with empty tabs left out. Same data rules as the tvOS page.
struct ItemDetailView: View {
    let itemID: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneNavigate) private var navigate
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// The item shown: changes in place when picking another version.
    @State private var currentItemID: String
    @State private var item: MediaItemDetailDTO?
    @State private var seasonEpisodes: [SeriesEpisodeDTO] = []
    @State private var seasonLabel: String?
    @State private var loadedSeasonKey: String?
    @State private var similar: SimilarItemsResponse?
    @State private var isLoading = true
    @State private var loadFailure: DetailLoadFailure?

    @State private var inWatchlist = false
    @State private var isFavorite = false
    @State private var isWatched = false
    @State private var isMutating = false

    /// Pre-play choices. They start on the server's pick; a nil subtitle means "Off".
    @State private var selectedAudioIndex: Int?
    @State private var selectedSubtitleIndex: Int?
    @State private var showMediaInfo = false
    @State private var selectedTab: DetailTab?

    init(itemID: String) {
        self.itemID = itemID
        _currentItemID = State(initialValue: itemID)
    }

    private var layout: LuneLayout { LuneLayout(sizeClass) }

    private var isInProgress: Bool {
        guard let progress = item?.progress else { return false }
        return progress.positionMS > 0 && !progress.completed
    }

    private var primaryPlayTitle: String {
        guard isInProgress, let progress = item?.progress else { return "Play" }
        return "Resume · \(DetailFormatting.timecode(ms: progress.positionMS))"
    }

    var body: some View {
        Group {
            if let item {
                content(item)
            } else if isLoading {
                LoadingStateView(message: "Loading details…")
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
        .luneAmbientSource(item.flatMap { $0.backdropURL ?? $0.posterURL })
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showMediaInfo) {
            if let item { MediaInfoSheet(item: item) }
        }
        .onChange(of: itemID) { _, newValue in
            currentItemID = newValue
        }
        .task(id: "\(currentItemID)::\(router.libraryRefreshEpoch)") {
            await loadData()
        }
    }

    // MARK: - Layout

    private func availableTabs(_ item: MediaItemDetailDTO) -> [DetailTab] {
        DetailTab.available(
            episodes: !seasonEpisodes.isEmpty,
            chapters: !item.chapters.isEmpty,
            cast: !item.cast.isEmpty,
            similar: similar.map { !$0.series.isEmpty || !$0.items.isEmpty } ?? false,
            // Always has the file's technical facts.
            details: true
        )
    }

    private func content(_ item: MediaItemDetailDTO) -> some View {
        let tabs = availableTabs(item)
        let currentTab = DetailTab.resolved(selectedTab, in: tabs)

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero(item)

                if let currentTab {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 12) {
                            DetailTabPicker(
                                tabs: tabs,
                                selection: Binding(get: { currentTab }, set: { selectedTab = $0 })
                            )
                            Spacer(minLength: 0)
                            if currentTab == .episodes, layout.isRegular, let seasonLabel {
                                Text(seasonLabel)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(LuneColor.inkSecondary)
                            }
                        }
                        .padding(.horizontal, layout.horizontalInset)

                        tabPanel(currentTab, item: item)
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
    }

    @ViewBuilder
    private func tabPanel(_ tab: DetailTab, item: MediaItemDetailDTO) -> some View {
        switch tab {
        case .episodes:
            seasonShelf(item)
        case .chapters:
            DetailShelf {
                ForEach(item.chapters) { chapter in
                    Button {
                        launchPlayback(item, startPositionMS: chapter.startMS)
                    } label: {
                        ChapterCard(
                            chapter: chapter,
                            fallbackArtwork: item.backdropURL,
                            width: layout.isRegular ? 260 : 200
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        case .cast:
            CastShelf(people: item.cast, showsTitle: false)
        case .similar:
            if let similar {
                DetailShelf {
                    ForEach(similar.series) { series in
                        SeriesPosterButton(series: series, width: layout.posterWidth)
                    }
                    ForEach(similar.items) { similarItem in
                        ItemPosterButton(item: similarItem, width: layout.posterWidth)
                    }
                }
            }
        case .details:
            VStack(alignment: .leading, spacing: 24) {
                if !item.genres.isEmpty || !item.studios.isEmpty
                    || (session.collectionsEnabled && !item.collections.isEmpty) {
                    DetailPillLinks(
                        genres: item.genres,
                        studios: item.studios,
                        collections: session.collectionsEnabled ? item.collections : []
                    )
                }
                DetailFactsList(facts: DetailFacts.facts(for: item))
            }
        }
    }

    private func hero(_ item: MediaItemDetailDTO) -> some View {
        DetailHeroBand(backdropPath: item.backdropURL, posterPath: item.posterURL, fallbackTitle: item.title) {
            seriesBreadcrumb(item)

            DetailTitle(title: item.title, originalTitle: item.originalTitle)

            if let tagline = item.tagline, !tagline.isEmpty {
                Text(tagline)
                    .font(.subheadline.italic())
                    .foregroundStyle(LuneColor.inkSecondary)
            }

            MetadataRow(
                ratings: LuneShellFormat.ratingBadges(
                    rating: item.rating,
                    ratingVotes: item.ratingVotes,
                    externalRatings: item.externalRatings,
                    activeSources: session.activeRatingSources,
                    isEpisode: item.kind == "episode"
                ),
                contentRating: item.contentRating,
                edition: item.edition,
                metaParts: [
                    item.year.flatMap { $0 > 0 ? String($0) : nil },
                    DetailFormatting.durationLabel(ms: item.durationMS),
                ],
                technicalPills: [
                    DetailFormatting.resolutionLabel(width: item.videoWidth, height: item.videoHeight),
                    DetailFormatting.hdrLabel(item.videoHDR),
                    DetailFormatting.audioChannelsLabel(item.audioChannels),
                ].compactMap { $0 },
                isDualAudio: item.dualAudio == true
            )

            if let overview = item.overview, !overview.isEmpty {
                ExpandableSynopsis(text: overview, lineLimit: 3)
            }

            actions(item)
                .padding(.top, 4)
        }
    }

    /// An episode links back to its series above the title (navigation, not a kicker). A film
    /// gets nothing there: no uppercase eyebrow above headings.
    @ViewBuilder
    private func seriesBreadcrumb(_ item: MediaItemDetailDTO) -> some View {
        if item.kind == "episode", let seriesTitle = item.seriesTitle, !seriesTitle.isEmpty {
            let code = DetailFormatting.episodeCode(
                season: item.seasonNumber,
                episode: item.episodeNumber,
                absolute: item.absoluteEpisodeNumber
            )
            // Through `luneNavigate`, so a series page already open behind this episode is gone
            // back to rather than pushed again.
            Button {
                navigate(.series(libraryID: item.libraryID, title: seriesTitle))
            } label: {
                HStack(spacing: 4) {
                    Text([code, seriesTitle].compactMap { $0 }.joined(separator: " · "))
                        .luneTabular()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                }
                .font(LuneFont.pill)
                .foregroundStyle(LuneColor.ink)
                // A line of meta text, tappable across the 44pt minimum.
                .luneHitTarget(drawnHeight: 20)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the series")
        }
    }

    /// Play / Resume (progress inside the white pill), Watchlist and More: everything else
    /// (Start Over, Version, Favourite, Mark watched, Audio & Subtitles, Media Info) is in More.
    private func actions(_ item: MediaItemDetailDTO) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    launchPlayback(item, startPositionMS: isInProgress ? item.progress?.positionMS : 0)
                } label: {
                    Label(primaryPlayTitle, systemImage: "play.fill")
                        .luneTabular()
                        .lineLimit(1)
                        .frame(maxWidth: layout.isRegular ? nil : .infinity)
                        .frame(minWidth: layout.isRegular ? 180 : 0)
                        .overlay(alignment: .bottom) {
                            if let fraction = DetailFacts.resumeFraction(item.progress, fallbackDurationMS: item.durationMS) {
                                DetailPillProgress(fraction: fraction)
                            }
                        }
                }
                .buttonStyle(LunePrimaryCTAStyle())

                Button {
                    Task { await toggleWatchlist() }
                } label: {
                    Label("Watchlist", systemImage: inWatchlist ? "bookmark.fill" : "bookmark")
                        .font(.headline)
                        .foregroundStyle(inWatchlist ? LuneColor.inkStrong : LuneColor.ink)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .accessibilityLabel(inWatchlist ? "Remove from Watchlist" : "Add to Watchlist")

                moreMenu(item)
            }
        }
        .disabled(isMutating)
    }

    private func moreMenu(_ item: MediaItemDetailDTO) -> some View {
        Menu {
            if isInProgress {
                Button("Start over", systemImage: "arrow.counterclockwise") {
                    launchPlayback(item, startPositionMS: 0)
                }
            }

            if item.versions.count >= 2 {
                versionsMenu(item)
            }

            Button(
                isFavorite ? "Remove from Favorites" : "Add to Favorites",
                systemImage: isFavorite ? "heart.fill" : "heart"
            ) {
                Task { await toggleFavorite() }
            }

            Button(
                isWatched ? "Mark unwatched" : "Mark watched",
                systemImage: isWatched ? "checkmark.circle.fill" : "checkmark.circle"
            ) {
                Task { await toggleWatched(item) }
            }

            if !item.audioTracks.isEmpty || !item.subtitles.isEmpty {
                tracksMenu(item)
            }

            Button("Media info", systemImage: "info.circle") {
                showMediaInfo = true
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

    private func tracksMenu(_ item: MediaItemDetailDTO) -> some View {
        Menu {
            if !item.audioTracks.isEmpty {
                Picker(selection: $selectedAudioIndex) {
                    ForEach(item.audioTracks) { track in
                        Text(DetailTrackLabels.audio(track)).tag(Optional(track.index))
                    }
                } label: {
                    Label("Audio", systemImage: "speaker.wave.2")
                }
                .pickerStyle(.menu)
            }
            if !item.subtitles.isEmpty {
                Picker(selection: $selectedSubtitleIndex) {
                    Text("Off").tag(Int?.none)
                    ForEach(item.subtitles) { subtitle in
                        Text(DetailTrackLabels.subtitle(subtitle)).tag(Optional(subtitle.index))
                    }
                } label: {
                    Label("Subtitles", systemImage: "captions.bubble")
                }
                .pickerStyle(.menu)
            }
        } label: {
            Label("Audio & subtitles", systemImage: selectedSubtitleIndex == nil ? "captions.bubble" : "captions.bubble.fill")
        }
        .menuActionDismissBehavior(.disabled)
    }

    private func versionsMenu(_ item: MediaItemDetailDTO) -> some View {
        Menu {
            ForEach(item.versions) { version in
                Button {
                    guard version.id != currentItemID else { return }
                    currentItemID = version.id
                } label: {
                    if version.id == item.id {
                        Label(versionLabel(version), systemImage: "checkmark")
                    } else {
                        Text(versionLabel(version))
                    }
                }
            }
        } label: {
            Label("Versions", systemImage: "square.stack.3d.up")
        }
    }

    /// The episode's season. Tapping another episode swaps this page to it.
    private func seasonShelf(_ item: MediaItemDetailDTO) -> some View {
        ScrollViewReader { proxy in
            DetailShelf {
                ForEach(seasonEpisodes) { episode in
                    let isCurrent = episode.item.id == item.id
                    Button {
                        if isCurrent {
                            launchPlayback(item, startPositionMS: item.progress?.completed == true ? 0 : item.progress?.positionMS)
                        } else {
                            currentItemID = episode.item.id
                        }
                    } label: {
                        BackdropCard(
                            title: episode.item.title,
                            subtitle: DetailFormatting.durationLabel(ms: episode.item.durationMS),
                            eyebrow: DetailFormatting.episodeCode(
                                season: episode.item.seasonNumber,
                                episode: episode.item.episodeNumber,
                                absolute: episode.item.absoluteEpisodeNumber
                            ),
                            artworkPath: episode.item.backdropURL ?? episode.item.posterURL ?? item.backdropURL,
                            progress: episodeProgress(episode),
                            trailingBadge: isCurrent ? "Viewing" : nil,
                            isWatched: episode.progress?.completed == true,
                            width: layout.isRegular ? 300 : 230
                        )
                    }
                    .buttonStyle(.plain)
                    .id(episode.item.id)
                    .contextMenu {
                        Button("Play", systemImage: "play.fill") {
                            let start = episode.progress?.completed == true ? 0 : episode.progress?.positionMS
                            router.play(itemID: episode.item.id, title: episode.item.title, startPositionMs: start)
                        }
                        Button("Play from the beginning", systemImage: "arrow.counterclockwise") {
                            router.play(itemID: episode.item.id, title: episode.item.title, startPositionMs: 0)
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
            .task(id: loadedSeasonKey) {
                // Open on the episode being viewed (e.g. E10 from Recently Added), once per
                // season load, after the lazy shelf has laid out; in-shelf taps don't re-scroll.
                await Task.yield()
                proxy.scrollTo(item.id, anchor: .leading)
            }
        }
    }

    private func episodeProgress(_ episode: SeriesEpisodeDTO) -> Double? {
        guard let progress = episode.progress, !progress.completed, progress.positionMS > 0 else { return nil }
        let duration = progress.durationMS > 0 ? progress.durationMS : episode.item.durationMS
        guard duration > 0 else { return nil }
        return Double(progress.positionMS) / Double(duration)
    }

    private func versionLabel(_ version: MediaVersionDTO) -> String {
        let edition = version.edition?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawLabel = version.versionLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !rawLabel.isEmpty {
            if !edition.isEmpty && !rawLabel.localizedCaseInsensitiveContains(edition) {
                parts.append(edition)
            }
            parts.append(rawLabel)
        } else {
            if !edition.isEmpty { parts.append(edition) }
            if let resolution = DetailFormatting.resolutionLabel(width: version.videoWidth, height: version.videoHeight) {
                parts.append(resolution)
            }
            if let hdr = DetailFormatting.hdrLabel(version.videoHDR) { parts.append(hdr) }
            if let codec = version.videoCodec, !codec.isEmpty { parts.append(codec.uppercased()) }
        }
        if let size = version.fileSize, size > 0, let sizeLabel = DetailFormatting.fileSizeLabel(size),
           !parts.joined(separator: " ").localizedCaseInsensitiveContains(sizeLabel) {
            parts.append(sizeLabel)
        }
        return parts.isEmpty ? "Version" : parts.joined(separator: " · ")
    }

    // MARK: - Playback & Mutations

    private func launchPlayback(_ item: MediaItemDetailDTO, startPositionMS: Int64?) {
        let subtitle = selectedSubtitleIndex.flatMap { index in item.subtitles.first { $0.index == index } }
        let burnIndex = subtitle?.requiresBurnIn == true ? subtitle?.streamIndex : nil
        // The picker starts on the server's pick, so nil here means the viewer turned subtitles off.
        let subtitleID = selectedSubtitleIndex.map(String.init) ?? PlaybackLaunchRequest.subtitlesOffID
        router.play(
            itemID: item.id,
            title: item.title,
            startPositionMs: startPositionMS,
            audioStreamIndex: selectedAudioIndex,
            subtitleID: subtitleID,
            burnSubtitleStreamIndex: burnIndex
        )
    }

    private func loadData() async {
        let targetID = currentItemID
        if item == nil { isLoading = true }
        loadFailure = nil
        do {
            let loaded = try await session.client.itemDetail(id: targetID)
            guard !Task.isCancelled, targetID == currentItemID else { return }

            let isNewItem = item?.id != loaded.id
            item = loaded
            inWatchlist = loaded.inWatchlist
            isFavorite = loaded.isFavorite
            isWatched = loaded.progress?.completed == true
            if isNewItem {
                selectedAudioIndex = loaded.selectedAudioIndex
                selectedSubtitleIndex = loaded.selectedSubtitleIndex
            }
            isLoading = false

            if loaded.kind == "episode", let seriesTitle = loaded.seriesTitle, !seriesTitle.isEmpty {
                let targetSeason = loaded.seasonNumber ?? 1
                let seasonKey = "\(loaded.libraryID)::\(seriesTitle)::\(targetSeason)::\(router.libraryRefreshEpoch)"
                if loadedSeasonKey != seasonKey || seasonEpisodes.isEmpty {
                    async let similarTask = try? session.client.similarItems(id: targetID, limit: 12)
                    async let seriesTask = try? session.client.seriesDetail(libraryID: loaded.libraryID, title: seriesTitle)
                    let (similarResult, seriesDetail) = await (similarTask, seriesTask)
                    guard !Task.isCancelled, targetID == currentItemID else { return }
                    similar = similarResult
                    if let seriesDetail,
                       let season = seriesDetail.seasons.first(where: { $0.seasonNumber == targetSeason }) {
                        seasonEpisodes = season.episodes
                        seasonLabel = season.isSpecials ? "Specials" : "Season \(season.seasonNumber)"
                        loadedSeasonKey = seasonKey
                    }
                    return
                }
            }
            let similarResult = try? await session.client.similarItems(id: targetID, limit: 12)
            guard !Task.isCancelled, targetID == currentItemID else { return }
            similar = similarResult
        } catch {
            guard !error.isCancellation, targetID == currentItemID else { return }
            loadFailure = DetailLoadFailure(error, title: nil)
            isLoading = false
        }
    }

    private func toggleWatchlist() async {
        isMutating = true
        defer { isMutating = false }
        let targetID = currentItemID
        let target = !inWatchlist
        do {
            if target {
                _ = try await session.client.addToWatchlist(itemID: targetID)
            } else {
                try await session.client.removeFromWatchlist(itemID: targetID)
            }
            guard targetID == currentItemID else { return }
            inWatchlist = target
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(target ? "Couldn’t add this to your watchlist." : "Couldn’t remove this from your watchlist.", error)
        }
    }

    private func toggleFavorite() async {
        isMutating = true
        defer { isMutating = false }
        let targetID = currentItemID
        let target = !isFavorite
        do {
            if target {
                _ = try await session.client.addToFavorites(itemID: targetID)
            } else {
                try await session.client.removeFromFavorites(itemID: targetID)
            }
            guard targetID == currentItemID else { return }
            isFavorite = target
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(target ? "Couldn’t add this to your favorites." : "Couldn’t remove this from your favorites.", error)
        }
    }

    private func toggleWatched(_ item: MediaItemDetailDTO) async {
        isMutating = true
        defer { isMutating = false }
        let target = !isWatched
        do {
            if target {
                _ = try await session.client.updateProgress(itemID: item.id, positionMS: item.durationMS, completed: true)
            } else {
                try await session.client.clearProgress(itemID: item.id)
            }
            isWatched = target
            // The epoch bump reloads this page (and Home) through `.task(id:)`.
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(target ? "Couldn’t mark this as watched." : "Couldn’t mark this as unwatched.", error)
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
