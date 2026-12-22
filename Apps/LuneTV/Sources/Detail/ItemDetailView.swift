import SwiftUI
import LuneKit
import LuneUI

/// Movie / episode page: one big picture, then tabs (lune-brand Detail archetype).
///
/// The hero is the full-bleed backdrop with the title sized by its length, a meta line with quiet
/// rating and tech chips, a three-line synopsis and at most four labelled pills: Play / Resume,
/// Watch Together, Watchlist and More (Start Over, Version, Favourite, Mark Watched, Audio &
/// Subtitles, Media Info). Below it, one tabbed panel: Episodes (an episode's season), Chapters,
/// Cast & crew, More like this and Details, with empty tabs left out.
public struct ItemDetailView: View {
    public let itemID: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentItemID: String
    @State private var focusedSeasonEpisodeID: String?
    @State private var loadedSeasonKey: String?
    @State private var didSetInitialFocus = false
    @State private var item: MediaItemDetailDTO?
    @State private var seasonEpisodes: [SeriesEpisodeDTO] = []
    @State private var seasonNumberLabel: String?
    @State private var similar: SimilarItemsResponse?
    @State private var isLoading = true
    @State private var loadFailure: DetailLoadFailure?
    @Environment(\.dismiss) private var leave

    @State private var inWatchlist = false
    @State private var isFavorite = false
    @State private var isWatched = false
    @State private var isMutating = false
    @State private var isStartingTogether = false
    @State private var togetherError: String?

    private enum HeroInlinePanel: Equatable {
        case tracks
        case mediaInfo
    }

    @State private var selectedAudioIndex: Int?
    @State private var selectedSubtitleIndex: Int?
    @State private var expandedPanel: HeroInlinePanel?
    @State private var selectedTab: DetailTab?
    /// Height of the tab strip and its panel, for where the page rests while focus is in the tabs.
    @State private var tabsSectionHeight: CGFloat = 0
    /// The hero backdrop on screen, which lights the room.
    @State private var shownBackdrop: String?

    @FocusState private var defaultFocusTarget: DetailFocusTarget?
    @Namespace private var actionNamespace

    public init(itemID: String) {
        self.itemID = itemID
        _currentItemID = State(initialValue: itemID)
    }

    /// The picture the hero is about to show: the focused season episode's, else the item's own.
    private var upcomingBackdropPath: String? {
        if let focusedSeasonEpisodeID,
           focusedSeasonEpisodeID != currentItemID,
           let episode = seasonEpisodes.first(where: { $0.item.id == focusedSeasonEpisodeID }) {
            return episode.item.backdropURL ?? episode.item.posterURL
        }
        return item.flatMap { $0.backdropURL ?? $0.posterURL }
    }

    private var enabledPosterBadges: [String] {
        session.currentUser?.preferences.posterBadges?.map(\.rawValue) ?? []
    }

    private var isInProgress: Bool {
        guard let progress = item?.progress else { return false }
        return progress.positionMS > 0 && !progress.completed
    }

    private var primaryPlayTitle: String {
        guard let progress = item?.progress, progress.positionMS > 0, !progress.completed else {
            return "Play"
        }
        return "Resume · \(DetailFormatting.timecode(ms: progress.positionMS))"
    }

    private var selectedSubtitleTrack: SubtitleStreamDTO? {
        guard let item, let idx = selectedSubtitleIndex else { return nil }
        return item.subtitles.first(where: { $0.index == idx })
    }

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

    public var body: some View {
        ZStack {
            LuneAmbientBackground().ignoresSafeArea()

            if let item {
                detailContent(item)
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
        // The hero picture on screen, as it appears, so the room changes with it; the focused
        // season episode's picture is rendered ahead from the moment focus lands on it, while the
        // page waits out its debounce and loads that episode.
        .luneAmbientSource(
            shownBackdrop ?? item.flatMap { $0.backdropURL ?? $0.posterURL },
            upcoming: upcomingBackdropPath,
            immediate: true
        )
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: itemID) { _, newValue in
            currentItemID = newValue
        }
        .task(id: focusedSeasonEpisodeID) {
            // Debounce so sweeping across the season shelf doesn't thrash episode detail loads.
            guard let targetID = focusedSeasonEpisodeID, targetID != currentItemID else { return }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            currentItemID = targetID
        }
        .task(id: "\(currentItemID)::\(router.libraryRefreshEpoch)") {
            await loadData()
        }
    }

    private func detailContent(_ item: MediaItemDetailDTO) -> some View {
        let tabs = availableTabs(item)
        let currentTab = DetailTab.resolved(selectedTab, in: tabs)

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroHeader(item)
                        .id(DetailScrollAnchor.top)

                    if let currentTab {
                        DetailTabsScrollMarker()

                        VStack(alignment: .leading, spacing: 0) {
                            DetailTabStrip(
                                tabs: tabs,
                                current: currentTab,
                                focus: $defaultFocusTarget,
                                onSelect: { selectedTab = $0 }
                            ) {
                                if currentTab == .episodes, let seasonNumberLabel {
                                    Text(seasonNumberLabel)
                                        .font(LuneFont.meta)
                                        .foregroundStyle(LuneColor.inkSecondary)
                                        .luneTabular()
                                }
                            }
                            .padding(.top, DetailPageMetrics.tabStripTopPadding)

                            tabPanel(currentTab, item: item)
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

    private func heroHeader(_ item: MediaItemDetailDTO) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            // Episodes link back to their series; films need no label above the title.
            seriesBreadcrumb(item)

            // Title + optional originalTitle
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title)
                    .luneDetailTitle(item.title)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(2)

                if let original = item.originalTitle,
                   !original.isEmpty,
                   original.caseInsensitiveCompare(item.title) != .orderedSame {
                    Text(original)
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(LuneColor.inkSecondary)
                        .lineLimit(1)
                }
            }

            // Meta line with quiet rating and tech chips
            metadataStrip(item)

            // Three lines; Select expands it in place.
            if let overview = item.overview, !overview.isEmpty {
                ExpandableSynopsisButton(text: overview)
            }

            actionBar(item)
                .padding(.top, 12)

            if let togetherError {
                Text(togetherError)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(LuneColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Inline Liquid Glass drawer for Audio & Subtitles or Media Info (opened from More)
            if let expandedPanel {
                inlineDetailPanel(expandedPanel, item: item)
                    // Still Room: under Reduce Motion the drawer dissolves in place, no slide.
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: DetailPageMetrics.heroCopyMaxWidth, alignment: .leading)
        .padding(.horizontal, DetailPageMetrics.gutter)
        .padding(.bottom, 24)
        .padding(.top, 180)
        .frame(maxWidth: .infinity, minHeight: DetailPageMetrics.heroMinHeight, alignment: .bottomLeading)
        .background(alignment: .top) {
            LuneArtworkImage(
                path: item.backdropURL ?? item.posterURL,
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

    @ViewBuilder
    private func seriesBreadcrumb(_ item: MediaItemDetailDTO) -> some View {
        if item.kind == "episode", let seriesTitle = item.seriesTitle, !seriesTitle.isEmpty {
            let code = DetailFormatting.episodeCode(
                season: item.seasonNumber,
                episode: item.episodeNumber,
                absolute: item.absoluteEpisodeNumber
            )
            let label = [code, seriesTitle].compactMap { $0 }.joined(separator: " · ")

            SeriesBreadcrumbLink(
                destination: .series(libraryID: item.libraryID, title: seriesTitle),
                label: label
            )
        }
    }

    private func metadataStrip(_ item: MediaItemDetailDTO) -> some View {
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

            if let edition = item.edition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty {
                LuneGlassPill(edition)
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

    // MARK: - Action Row

    /// At most four labelled pills: Play / Resume, Watch Together, Watchlist, More.
    private func actionBar(_ item: MediaItemDetailDTO) -> some View {
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 20) {
                LunePrimaryButton(
                    primaryPlayTitle,
                    systemImage: "play.fill",
                    progress: DetailFacts.resumeFraction(item.progress, fallbackDurationMS: item.durationMS)
                ) {
                    launchPlayback(item: item, startPositionMS: isInProgress ? item.progress?.positionMS : 0)
                }
                .focused($defaultFocusTarget, equals: .play)
                .glassEffectID("item-play", in: actionNamespace)

                if session.systemInfo?.watchTogetherEnabled == true {
                    LuneSecondaryGlassButton(
                        isStartingTogether ? "Opening the room…" : "Watch Together",
                        systemImage: "person.2",
                        minHeight: 60
                    ) {
                        startWatchTogether(item: item)
                    }
                    .focused($defaultFocusTarget, equals: .together)
                    .glassEffectID("item-together", in: actionNamespace)
                }

                LuneSecondaryGlassButton(
                    "Watchlist",
                    systemImage: inWatchlist ? "bookmark.fill" : "bookmark",
                    isActive: inWatchlist,
                    minHeight: 60
                ) {
                    Task { await toggleWatchlist() }
                }
                .accessibilityLabel(inWatchlist ? "Remove from Watchlist" : "Add to Watchlist")
                .focused($defaultFocusTarget, equals: .watchlist)
                .glassEffectID("item-watchlist", in: actionNamespace)

                moreMenu(item)
                    .focused($defaultFocusTarget, equals: .more)
                    .glassEffectID("item-more", in: actionNamespace)
            }
        }
    }

    /// Start Over, Version, Favourite, Mark Watched, Audio & Subtitles and Media Info.
    private func moreMenu(_ item: MediaItemDetailDTO) -> some View {
        LuneGlassMenu("More", systemImage: "ellipsis", minHeight: 60) {
            if isInProgress {
                Button {
                    launchPlayback(item: item, startPositionMS: 0)
                } label: {
                    Label("Start over", systemImage: "arrow.counterclockwise")
                }
            }

            if item.versions.count >= 2 {
                // A nested menu rather than a dialog opened from the menu: tvOS can drop a dialog
                // presented while the menu is still dismissing.
                Menu {
                    ForEach(item.versions) { version in
                        Button {
                            guard version.id != currentItemID else { return }
                            currentItemID = version.id
                        } label: {
                            let label = versionOptionLabel(version)
                            if version.id == item.id {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                } label: {
                    Label("Version: \(currentVersionButtonTitle(item))", systemImage: "square.stack.3d.up")
                }
            }

            Button {
                Task { await toggleFavorite() }
            } label: {
                Label(
                    isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: isFavorite ? "heart.fill" : "heart"
                )
            }

            Button {
                Task { await toggleWatched(item) }
            } label: {
                Label(
                    isWatched ? "Mark unwatched" : "Mark watched",
                    systemImage: isWatched ? "checkmark.circle.fill" : "checkmark.circle"
                )
            }

            if !item.audioTracks.isEmpty || !item.subtitles.isEmpty {
                let isTracksOpen = expandedPanel == .tracks
                Button {
                    withAnimation(reduceMotion ? LuneMotion.reducedDissolve : LuneMotion.settle) {
                        expandedPanel = isTracksOpen ? nil : .tracks
                    }
                } label: {
                    Label("Audio & subtitles", systemImage: isTracksOpen ? "captions.bubble.fill" : "captions.bubble")
                }
            }

            let isInfoOpen = expandedPanel == .mediaInfo
            Button {
                withAnimation(reduceMotion ? LuneMotion.reducedDissolve : LuneMotion.settle) {
                    expandedPanel = isInfoOpen ? nil : .mediaInfo
                }
            } label: {
                Label("Media info", systemImage: isInfoOpen ? "info.circle.fill" : "info.circle")
            }
        }
    }

    @ViewBuilder
    private func inlineDetailPanel(_ panel: HeroInlinePanel, item: MediaItemDetailDTO) -> some View {
        Group {
            switch panel {
            case .tracks:
                InlineTracksPanel(
                    audioTracks: item.audioTracks,
                    subtitles: item.subtitles,
                    selectedAudioIndex: $selectedAudioIndex,
                    selectedSubtitleIndex: $selectedSubtitleIndex
                )
            case .mediaInfo:
                InlineMediaInfoPanel(item: item)
            }
        }
        .frame(maxWidth: 1080, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .background {
            Color.clear
                .glassEffect(
                    .regular,
                    in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .focusSection()
    }

    // MARK: - Tabs

    @ViewBuilder
    private func tabPanel(_ tab: DetailTab, item: MediaItemDetailDTO) -> some View {
        switch tab {
        case .episodes:
            seasonEpisodesShelf(item)
        case .chapters:
            chaptersShelf(item)
        case .cast:
            CastShelfView(title: nil, people: item.cast)
        case .similar:
            if let similar {
                similarShelf(similar)
            }
        case .details:
            VStack(alignment: .leading, spacing: 36) {
                DetailLinkPillsRow(
                    genres: item.genres,
                    studios: item.studios,
                    collections: session.collectionsEnabled ? item.collections : []
                )
                DetailFactsGrid(facts: DetailFacts.facts(for: item))
            }
        }
    }

    /// The episode's season. Focusing a card swaps this page to that episode (debounced).
    private func seasonEpisodesShelf(_ item: MediaItemDetailDTO) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 36) {
                    ForEach(seasonEpisodes) { ep in
                        DetailEpisodeNavCard(
                            episode: ep,
                            fallbackBackdropPath: item.backdropURL ?? item.posterURL,
                            isCurrentEpisode: ep.item.id == item.id,
                            onPlay: {
                                let startMS = (ep.progress?.completed == true) ? 0 : ep.progress?.positionMS
                                router.play(
                                    itemID: ep.item.id,
                                    title: ep.item.title,
                                    startPositionMs: startMS
                                )
                            },
                            onStartOver: {
                                router.play(itemID: ep.item.id, title: ep.item.title, startPositionMs: 0)
                            },
                            onToggleWatched: {
                                Task { await toggleSeasonEpisodeWatched(ep) }
                            },
                            onSelect: {
                                currentItemID = ep.item.id
                                if ep.item.id == item.id {
                                    let startMS = (item.progress?.completed == true) ? 0 : item.progress?.positionMS
                                    launchPlayback(item: item, startPositionMS: startMS)
                                } else {
                                    let startMS = (ep.progress?.completed == true) ? 0 : ep.progress?.positionMS
                                    router.play(
                                        itemID: ep.item.id,
                                        title: ep.item.title,
                                        startPositionMs: startMS
                                    )
                                }
                            },
                            onFocusChange: { focused in
                                if focused {
                                    focusedSeasonEpisodeID = ep.item.id
                                } else if focusedSeasonEpisodeID == ep.item.id {
                                    focusedSeasonEpisodeID = nil
                                }
                            }
                        )
                        .id(ep.item.id)
                    }
                }
                .padding(.vertical, 20)
            }
            // Content margins (not padding) so scrolling an episode to the leading edge keeps the inset.
            .contentMargins(.horizontal, DetailPageMetrics.gutter, for: .scrollContent)
            .scrollClipDisabled()
            .task(id: loadedSeasonKey) {
                // Open the shelf on the episode being viewed (e.g. E10 picked from Recently Added),
                // once per season load; never while focus is moving through the shelf itself.
                guard focusedSeasonEpisodeID == nil else { return }
                await Task.yield()
                proxy.scrollTo(item.id, anchor: .leading)
            }
        }
    }

    private func chaptersShelf(_ item: MediaItemDetailDTO) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Same gap as the Home / Search shelves, so a focused (lifted) card keeps clear space.
            LazyHStack(spacing: 36) {
                ForEach(item.chapters) { chapter in
                    let chapterTitle = chapter.title?.isEmpty == false
                        ? chapter.title!
                        : "Chapter \(chapter.index + 1)"

                    Button {
                        launchPlayback(item: item, startPositionMS: chapter.startMS)
                    } label: {
                        if let thumbnailURL = chapter.thumbnailURL, !thumbnailURL.isEmpty {
                            ZStack(alignment: .bottomLeading) {
                                LuneArtworkImage(
                                    path: thumbnailURL,
                                    contentMode: .fill,
                                    alignment: .center,
                                    fallbackMarkSize: 40
                                )
                                .frame(width: 340, height: 191)

                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: LuneColor.scrimInk.opacity(0.28), location: 0.42),
                                        .init(color: LuneColor.scrimInk.opacity(0.84), location: 1.0),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .allowsHitTesting(false)

                                if chapter.isSkippable {
                                    VStack {
                                        HStack {
                                            Spacer(minLength: 0)
                                            LuneGlassPill(chapter.kind.capitalized)
                                        }
                                        .padding(14)
                                        Spacer(minLength: 0)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        Text(DetailFormatting.timecode(ms: chapter.startMS))
                                            .font(LuneFont.pill)
                                            .foregroundStyle(LuneColor.inkSecondary)
                                            .monospacedDigit()

                                        if chapter.endMS > chapter.startMS,
                                           let dur = DetailFormatting.durationLabel(ms: chapter.endMS - chapter.startMS) {
                                            Text("· \(dur)")
                                                .font(LuneFont.pill)
                                                .foregroundStyle(LuneColor.inkSecondary)
                                                .monospacedDigit()
                                        }
                                    }

                                    Text(chapterTitle)
                                        .font(LuneFont.cardTitle)
                                        .foregroundStyle(LuneColor.ink)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(.horizontal, 18)
                                .padding(.bottom, 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(width: 340, height: 191)
                            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )
                            // Copy over the picture's dark scrim stays light in Light mode too.
                            .environment(\.colorScheme, .dark)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 10) {
                                    Text(DetailFormatting.timecode(ms: chapter.startMS))
                                        .font(LuneFont.pill)
                                        .foregroundStyle(LuneColor.inkSecondary)
                                        .luneTabular()

                                    Spacer(minLength: 0)

                                    if chapter.isSkippable {
                                        LuneGlassPill(chapter.kind.capitalized)
                                    }
                                }

                                Text(chapterTitle)
                                    .font(LuneFont.cardTitle)
                                    .foregroundStyle(LuneColor.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                Spacer(minLength: 0)

                                if chapter.endMS > chapter.startMS,
                                   let dur = DetailFormatting.durationLabel(ms: chapter.endMS - chapter.startMS) {
                                    Text(dur)
                                        .font(LuneFont.cardSubtitle)
                                        .foregroundStyle(LuneColor.inkMuted)
                                        .luneTabular()
                                }
                            }
                            .padding(22)
                            .frame(width: 310, height: 152, alignment: .topLeading)
                            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                        }
                    }
                    .buttonStyle(.card)
                    .buttonBorderShape(.roundedRectangle(radius: LuneRadius.md))
                }
            }
            .padding(.horizontal, DetailPageMetrics.gutter)
            .padding(.vertical, 16)
        }
        .scrollClipDisabled()
    }

    private func currentVersionButtonTitle(_ item: MediaItemDetailDTO) -> String {
        if let active = item.versions.first(where: { $0.id == item.id }) {
            let label = versionOptionLabel(active, includeSize: false)
            if !label.isEmpty {
                return label
            }
        }
        if let edition = item.edition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty {
            return edition
        }
        if let label = item.versionLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        return "Version"
    }

    private func versionOptionLabel(_ version: MediaVersionDTO, includeSize: Bool = true) -> String {
        let edition = version.edition?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawLabel = version.versionLabel.trimmingCharacters(in: .whitespacesAndNewlines)

        var parts: [String] = []
        if !rawLabel.isEmpty {
            if !edition.isEmpty && !rawLabel.localizedCaseInsensitiveContains(edition) {
                parts.append(edition)
            }
            parts.append(rawLabel)
        } else {
            if !edition.isEmpty {
                parts.append(edition)
            }
            if let res = DetailFormatting.resolutionLabel(width: version.videoWidth, height: version.videoHeight) {
                parts.append(res)
            }
            if let hdr = DetailFormatting.hdrLabel(version.videoHDR) {
                parts.append(hdr)
            }
            if let codec = version.videoCodec, !codec.isEmpty {
                parts.append(codec.uppercased())
            }
        }

        if includeSize, let size = version.fileSize, size > 0,
           let sizeLabel = DetailFormatting.fileSizeLabel(size),
           !parts.joined(separator: " ").localizedCaseInsensitiveContains(sizeLabel) {
            parts.append(sizeLabel)
        }

        return parts.isEmpty ? "Version" : parts.joined(separator: " · ")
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

                ForEach(similar.items) { similarItem in
                    let score = LuneShellFormat.posterRating(
                        rating: similarItem.rating,
                        ratingVotes: similarItem.ratingVotes,
                        externalRatings: similarItem.externalRatings,
                        activeSources: session.activeRatingSources,
                        isEpisode: similarItem.kind == "episode"
                    )
                    let badges = LunePosterBadgeItem.build(
                        enabledBadges: enabledPosterBadges,
                        resolution: DetailFormatting.resolutionLabel(width: similarItem.videoWidth, height: similarItem.videoHeight),
                        hdrFormat: DetailFormatting.hdrLabel(similarItem.videoHDR),
                        isDualAudio: similarItem.dualAudio == true,
                        rating: score
                    )
                    let subtitle = [
                        similarItem.year.map(String.init),
                        DetailFormatting.durationLabel(ms: similarItem.durationMS)
                    ].compactMap { $0 }.joined(separator: " · ")

                    DetailPosterNavCard(
                        destination: .item(id: similarItem.id),
                        title: similarItem.title,
                        subtitle: subtitle.isEmpty ? nil : subtitle,
                        artworkPath: similarItem.posterURL,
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
            Text("Loading details…")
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

    // MARK: - Playback & Mutations

    private func startWatchTogether(item: MediaItemDetailDTO) {
        guard !isStartingTogether else { return }
        isStartingTogether = true
        togetherError = nil
        let startMS = isInProgress ? (item.progress?.positionMS ?? 0) : 0
        Task {
            defer { isStartingTogether = false }
            do {
                _ = try await together.create(itemID: item.id, positionMS: startMS)
                launchPlayback(item: item, startPositionMS: startMS)
            } catch {
                togetherError = WatchTogetherCoordinator.message(for: error, fallback: "Couldn’t start Watch Together. Try again.")
            }
        }
    }

    private func launchPlayback(item: MediaItemDetailDTO, startPositionMS: Int64?) {
        let subTrack = selectedSubtitleTrack
        let burnIndex = (subTrack?.requiresBurnIn == true) ? subTrack?.streamIndex : nil
        // The picker starts on the server's pick, so nil here means the viewer has subtitles off.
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
        if item == nil {
            isLoading = true
        }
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
                expandedPanel = nil
            } else {
                if selectedAudioIndex == nil {
                    selectedAudioIndex = loaded.selectedAudioIndex
                }
                if selectedSubtitleIndex == nil {
                    selectedSubtitleIndex = loaded.selectedSubtitleIndex
                }
            }
            isLoading = false

            if loaded.kind == "episode", let seriesTitle = loaded.seriesTitle, !seriesTitle.isEmpty {
                let targetSeason = loaded.seasonNumber ?? 1
                let seasonKey = "\(loaded.libraryID)::\(seriesTitle)::\(targetSeason)::\(router.libraryRefreshEpoch)"
                let needsSeasonRefresh = loadedSeasonKey != seasonKey || seasonEpisodes.isEmpty

                if needsSeasonRefresh {
                    async let similarTask = try? session.client.similarItems(id: targetID, limit: 12)
                    async let seriesTask = try? session.client.seriesDetail(libraryID: loaded.libraryID, title: seriesTitle)
                    let (sim, seriesDetail) = await (similarTask, seriesTask)
                    guard !Task.isCancelled, targetID == currentItemID else { return }
                    similar = sim
                    if let seriesDetail,
                       let season = seriesDetail.seasons.first(where: { $0.seasonNumber == targetSeason }) {
                        seasonEpisodes = season.episodes
                        seasonNumberLabel = season.isSpecials ? "Specials" : "Season \(season.seasonNumber)"
                        loadedSeasonKey = seasonKey
                    }
                } else if similar == nil {
                    let sim = try? await session.client.similarItems(id: targetID, limit: 12)
                    guard !Task.isCancelled, targetID == currentItemID else { return }
                    similar = sim
                }
            } else {
                let sim = try? await session.client.similarItems(id: targetID, limit: 12)
                guard !Task.isCancelled, targetID == currentItemID else { return }
                similar = sim
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, targetID == currentItemID else { return }
            loadFailure = DetailLoadFailure(error, title: nil)
            isLoading = false
        }
    }

    private func toggleWatchlist() async {
        guard !isMutating else { return }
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
        guard !isMutating else { return }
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
        guard !isMutating else { return }
        isMutating = true
        defer { isMutating = false }
        let target = !isWatched
        do {
            if target {
                _ = try await session.client.updateProgress(
                    itemID: item.id,
                    positionMS: item.durationMS,
                    completed: true
                )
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

    private func toggleSeasonEpisodeWatched(_ ep: SeriesEpisodeDTO) async {
        guard !isMutating else { return }
        isMutating = true
        defer { isMutating = false }
        let watched = ep.progress?.completed == true
        do {
            if watched {
                try await session.client.clearProgress(itemID: ep.item.id)
            } else {
                _ = try await session.client.updateProgress(
                    itemID: ep.item.id,
                    positionMS: ep.item.durationMS,
                    completed: true
                )
            }
            // The epoch bump reloads this page (and Home) through `.task(id:)`.
            router.notifyLibraryMutation()
        } catch {
            router.showFailure(watched ? "Couldn’t mark this as unwatched." : "Couldn’t mark this as watched.", error)
        }
    }
}

// MARK: - Focus-Adaptive Series Breadcrumb Link

private struct SeriesBreadcrumbLink: View {
    let destination: AppDestination
    let label: String

    @Environment(\.luneNavigate) private var navigate
    @FocusState private var isFocused: Bool

    var body: some View {
        // Through `luneNavigate`, not a `NavigationLink`, so a series page already open behind
        // this episode is gone back to rather than pushed again.
        Button {
            navigate(destination)
        } label: {
            HStack(spacing: 8) {
                Text(label)
                    .font(LuneFont.pill)
                    .tracking(0.6)
                    .luneTabular()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(LuneColor.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(LuneColor.tone.opacity(isFocused ? 0.22 : 0.12))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        LuneColor.tone.opacity(isFocused ? 0.48 : 0.18),
                        lineWidth: 1
                    )
            )
            .scaleEffect(isFocused ? 1.05 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isFocused)
        }
        .buttonStyle(LuneNoPlatterButtonStyle())
        .focused($isFocused)
    }
}

// MARK: - Inline Audio & Subtitles Panel (Dynamic Liquid Glass Drawer)

private struct InlineTracksPanel: View {
    let audioTracks: [AudioTrackDTO]
    let subtitles: [SubtitleStreamDTO]
    @Binding var selectedAudioIndex: Int?
    @Binding var selectedSubtitleIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: LuneSpacing.fieldGroupGap) {
            if !audioTracks.isEmpty {
                VStack(alignment: .leading, spacing: LuneSpacing.fieldHeaderToControl) {
                    Text("Audio")
                        .font(.system(size: 14, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(LuneColor.inkMuted)

                    ScrollView(.horizontal, showsIndicators: true) {
                        GlassEffectContainer(spacing: 14) {
                            HStack(spacing: 14) {
                                ForEach(audioTracks) { track in
                                    let isSelected = selectedAudioIndex == track.index
                                    LuneSecondaryGlassButton(
                                        audioTrackLabel(track),
                                        systemImage: isSelected ? "checkmark" : nil,
                                        isActive: isSelected
                                    ) {
                                        selectedAudioIndex = track.index
                                    }
                                }
                            }
                            .padding(.vertical, 10)
                            .padding(.horizontal, 8)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .clipped()
                }
            }

            if !subtitles.isEmpty {
                VStack(alignment: .leading, spacing: LuneSpacing.fieldHeaderToControl) {
                    Text("Subtitles")
                        .font(.system(size: 14, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(LuneColor.inkMuted)

                    ScrollView(.horizontal, showsIndicators: true) {
                        GlassEffectContainer(spacing: 14) {
                            HStack(spacing: 14) {
                                LuneSecondaryGlassButton(
                                    "Off",
                                    systemImage: selectedSubtitleIndex == nil ? "checkmark" : nil,
                                    isActive: selectedSubtitleIndex == nil
                                ) {
                                    selectedSubtitleIndex = nil
                                }

                                ForEach(subtitles) { sub in
                                    let isSelected = selectedSubtitleIndex == sub.index
                                    LuneSecondaryGlassButton(
                                        subtitleTrackLabel(sub),
                                        systemImage: isSelected ? "checkmark" : nil,
                                        isActive: isSelected
                                    ) {
                                        selectedSubtitleIndex = sub.index
                                    }
                                }
                            }
                            .padding(.vertical, 10)
                            .padding(.horizontal, 8)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .clipped()
                }
            }
        }
    }

    private func audioTrackLabel(_ track: AudioTrackDTO) -> String {
        var parts: [String] = [DetailFormatting.languageDisplayName(track.language)]
        parts.append(track.codec.uppercased())
        if let ch = DetailFormatting.audioChannelsLabel(track.channels) {
            parts.append(ch)
        }
        return parts.joined(separator: " · ")
    }

    private func subtitleTrackLabel(_ sub: SubtitleStreamDTO) -> String {
        var base = sub.label.isEmpty ? DetailFormatting.languageDisplayName(sub.language) : sub.label
        if sub.forced == true && !base.localizedCaseInsensitiveContains("forced") {
            base += " · Forced"
        }
        if sub.requiresBurnIn == true {
            base += " · Burn-in"
        }
        return base
    }
}

// MARK: - Inline Media Info Panel (Infuse-Style Concise Specs)

private struct InlineMediaInfoPanel: View {
    let item: MediaItemDetailDTO

    private var videoSummary: String { DetailFacts.videoSummary(item) }
    private var audioSummary: String { DetailFacts.audioSummary(item) }
    private var fileSummary: String { DetailFacts.fileSummary(item) }
    private var subtitleSummary: String { DetailFacts.subtitleSummary(item) }

    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(minimum: 200), alignment: .leading),
                GridItem(.flexible(minimum: 200), alignment: .leading),
            ],
            spacing: 18
        ) {
            specCell(label: "Video", value: videoSummary)
            specCell(label: "Audio", value: audioSummary)
            specCell(label: "File", value: fileSummary)
            specCell(label: "Subtitles", value: subtitleSummary)

            if let edition = item.edition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty {
                specCell(label: "Edition", value: edition)
            }

            if let releaseGroup = item.releaseGroup, !releaseGroup.isEmpty {
                specCell(label: "Release", value: releaseGroup)
            }
        }
    }

    private func specCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(LuneColor.inkMuted)
            Text(value)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(LuneColor.ink)
                .luneTabular()
                .lineLimit(1)
        }
    }
}
