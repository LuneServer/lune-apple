import SwiftUI
import LuneKit
import LuneUI

/// Full-bleed Movie / Episode Detail screen with atmospheric backdrop, Liquid Glass action bar,
/// pre-play Audio/Subtitle picker, Media Info sheet, clickable Chapters, More from Season shelf,
/// Cast shelf, Genres & Studios pills, and More Like This shelf.
public struct ItemDetailView: View {
    public let itemID: String

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together

    @State private var currentItemID: String
    @State private var focusedSeasonEpisodeID: String?
    @State private var loadedSeasonKey: String?
    @State private var didSetInitialFocus = false
    @State private var item: MediaItemDetailDTO?
    @State private var seasonEpisodes: [SeriesEpisodeDTO] = []
    @State private var seasonNumberLabel: String?
    @State private var similar: SimilarItemsResponse?
    @State private var isLoading = true
    @State private var errorMessage: String?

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
    @State private var showVersionPicker = false

    private enum DetailFocusTarget: Hashable {
        case play
    }

    @FocusState private var defaultFocusTarget: DetailFocusTarget?
    @Namespace private var actionNamespace

    public init(itemID: String) {
        self.itemID = itemID
        _currentItemID = State(initialValue: itemID)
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

    public var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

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
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 56) {
                heroHeader(item)

                if !item.chapters.isEmpty {
                    chaptersSection(item)
                }

                if !seasonEpisodes.isEmpty {
                    moreFromSeasonSection(item)
                }

                if !item.cast.isEmpty {
                    CastShelfView(people: item.cast)
                }

                if !item.genres.isEmpty || !item.studios.isEmpty {
                    genresAndStudiosSection(item)
                }

                if session.collectionsEnabled && !item.collections.isEmpty {
                    collectionsSection(item)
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

    private func heroHeader(_ item: MediaItemDetailDTO) -> some View {
        // Chapters are the first shelf under the hero whenever they exist (movies and episodes alike),
        // so tighten the hero to keep their thumbnails fully on the first screen.
        let hasLeadingChapterThumbnails = item.chapters.contains { $0.thumbnailURL?.isEmpty == false }

        return HStack(alignment: .bottom, spacing: 48) {
            LuneArtworkImage(path: item.posterURL ?? item.backdropURL, alignment: .top, fallbackMarkSize: 56)
                .frame(width: 260, height: 390)
                .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.55), radius: 28, y: 14)

            VStack(alignment: .leading, spacing: 18) {
                // Eyebrow / clickable series breadcrumb
                eyebrowView(item)

                // Title + optional originalTitle
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title)
                        .font(LuneFont.heroTitle)
                        .tracking(LuneFont.Tracking.heroTitle)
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

                // Tabular metadata & tech strip
                metadataStrip(item)

                // 3-line inline expandable Liquid Glass synopsis
                if let overview = item.overview, !overview.isEmpty {
                    ExpandableSynopsisButton(text: overview)
                }

                // Liquid Glass Action Bar
                actionBar(item)
                    .padding(.top, 8)

                if let togetherError {
                    Text(togetherError)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(LuneColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Dynamic inline Liquid Glass drawer for Audio & Subtitles or Media Info
                if let expandedPanel {
                    inlineDetailPanel(expandedPanel, item: item)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 80)
        .padding(.bottom, 40)
        .padding(.top, hasLeadingChapterThumbnails ? 140 : 180)
        .frame(maxWidth: .infinity, minHeight: hasLeadingChapterThumbnails ? 716 : 760, alignment: .bottomLeading)
        .background(alignment: .top) {
            LuneArtworkImage(
                path: item.backdropURL ?? item.posterURL,
                contentMode: .fill,
                alignment: .top,
                fallbackMarkSize: 80
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(LuneHeroScrim(includeLeftScrim: true, includeTopVignette: true))
        }
        .clipped()
        // Artwork stays dark in Light mode too (lune-web's dark header band).
        .luneCinemaBand()
        .focusSection()
    }

    @ViewBuilder
    private func eyebrowView(_ item: MediaItemDetailDTO) -> some View {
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
        } else {
            Text(item.kind == "movie" ? "MOVIE" : item.kind.uppercased())
                .font(LuneFont.pill)
                .tracking(1.6)
                .foregroundStyle(LuneColor.inkSecondary)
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
                LuneTelemetryPill("DUAL AUDIO")
            }
        }
    }

    private func actionBar(_ item: MediaItemDetailDTO) -> some View {
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 20) {
                LunePrimaryButton(primaryPlayTitle, systemImage: "play.fill") {
                    launchPlayback(item: item, startPositionMS: isInProgress ? item.progress?.positionMS : 0)
                }
                .focused($defaultFocusTarget, equals: .play)
                .glassEffectID("item-play", in: actionNamespace)

                if isInProgress {
                    LuneSecondaryGlassButton("Start Over", systemImage: "arrow.counterclockwise", minHeight: 60) {
                        launchPlayback(item: item, startPositionMS: 0)
                    }
                    .glassEffectID("item-startover", in: actionNamespace)
                }

                if item.versions.count >= 2 {
                    LuneSecondaryGlassButton(
                        currentVersionButtonTitle(item),
                        systemImage: "square.stack.3d.up",
                        minHeight: 60
                    ) {
                        showVersionPicker = true
                    }
                    .glassEffectID("item-versions", in: actionNamespace)
                    .confirmationDialog(
                        "Select Version",
                        isPresented: $showVersionPicker,
                        titleVisibility: .visible
                    ) {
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
                        Button("Cancel", role: .cancel) {}
                    }
                }

                if session.systemInfo?.watchTogetherEnabled == true {
                    LuneIconGlassButton(
                        systemImage: isStartingTogether ? "ellipsis" : "person.2",
                        accessibilityLabel: "Watch Together"
                    ) {
                        startWatchTogether(item: item)
                    }
                    .disabled(isStartingTogether)
                    .glassEffectID("item-together", in: actionNamespace)
                }

                LuneIconGlassButton(
                    systemImage: inWatchlist ? "bookmark.fill" : "bookmark",
                    accessibilityLabel: inWatchlist ? "Remove from Watchlist" : "Add to Watchlist",
                    tintColor: inWatchlist ? LuneColor.tone.opacity(0.18) : nil,
                    foregroundColor: inWatchlist ? LuneColor.inkStrong : LuneColor.ink
                ) {
                    Task { await toggleWatchlist() }
                }
                .glassEffectID("item-watchlist", in: actionNamespace)

                LuneIconGlassButton(
                    systemImage: isFavorite ? "heart.fill" : "heart",
                    accessibilityLabel: isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    tintColor: isFavorite ? LuneColor.danger.opacity(0.24) : nil,
                    foregroundColor: isFavorite ? LuneColor.danger : LuneColor.ink
                ) {
                    Task { await toggleFavorite() }
                }
                .glassEffectID("item-favorite", in: actionNamespace)

                LuneIconGlassButton(
                    systemImage: isWatched ? "checkmark.circle.fill" : "checkmark.circle",
                    accessibilityLabel: isWatched ? "Mark Unwatched" : "Mark Watched",
                    tintColor: isWatched ? LuneColor.tone.opacity(0.18) : nil,
                    foregroundColor: isWatched ? LuneColor.inkStrong : LuneColor.ink
                ) {
                    Task { await toggleWatched(item) }
                }
                .glassEffectID("item-watched", in: actionNamespace)

                if !item.audioTracks.isEmpty || !item.subtitles.isEmpty {
                    let isTracksOpen = expandedPanel == .tracks
                    LuneIconGlassButton(
                        systemImage: isTracksOpen ? "captions.bubble.fill" : "captions.bubble",
                        accessibilityLabel: "Audio & Subtitles",
                        tintColor: isTracksOpen ? LuneColor.tone.opacity(0.18) : nil,
                        foregroundColor: isTracksOpen ? LuneColor.inkStrong : LuneColor.ink
                    ) {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                            expandedPanel = isTracksOpen ? nil : .tracks
                        }
                    }
                    .glassEffectID("item-tracks", in: actionNamespace)
                }

                let isInfoOpen = expandedPanel == .mediaInfo
                LuneIconGlassButton(
                    systemImage: isInfoOpen ? "info.circle.fill" : "info.circle",
                    accessibilityLabel: "Media Info",
                    tintColor: isInfoOpen ? LuneColor.tone.opacity(0.18) : nil,
                    foregroundColor: isInfoOpen ? LuneColor.inkStrong : LuneColor.ink
                ) {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                        expandedPanel = isInfoOpen ? nil : .mediaInfo
                    }
                }
                .glassEffectID("item-info", in: actionNamespace)
            }
        }
        .disabled(isMutating)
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

    private func moreFromSeasonSection(_ item: MediaItemDetailDTO) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(seasonNumberLabel ?? "More from Season")
                .font(LuneFont.sectionTitle)
                .tracking(LuneFont.Tracking.sectionTitle)
                .foregroundStyle(LuneColor.ink)
                .padding(.horizontal, 80)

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
                .contentMargins(.horizontal, 80, for: .scrollContent)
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
        .focusSection()
    }

    private func chaptersSection(_ item: MediaItemDetailDTO) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Chapters")
                .font(LuneFont.sectionTitle)
                .tracking(LuneFont.Tracking.sectionTitle)
                .foregroundStyle(LuneColor.ink)
                .padding(.horizontal, 80)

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
                                            .init(color: Color.black.opacity(0.28), location: 0.42),
                                            .init(color: Color.black.opacity(0.84), location: 1.0),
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
                .padding(.horizontal, 80)
                .padding(.vertical, 16)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    private func genresAndStudiosSection(_ item: MediaItemDetailDTO) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Genres & Studios")
                .font(LuneFont.sectionTitle)
                .tracking(LuneFont.Tracking.sectionTitle)
                .foregroundStyle(LuneColor.ink)
                .padding(.horizontal, 80)

            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 22) {
                    HStack(spacing: 22) {
                        ForEach(item.genres, id: \.self) { genre in
                            DiscoverGlassPillLink(kind: .genre, value: genre)
                        }
                        ForEach(item.studios, id: \.self) { studio in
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

    private func collectionsSection(_ item: MediaItemDetailDTO) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Collections")
                .font(LuneFont.sectionTitle)
                .tracking(LuneFont.Tracking.sectionTitle)
                .foregroundStyle(LuneColor.ink)
                .padding(.horizontal, 80)

            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 22) {
                    HStack(spacing: 22) {
                        ForEach(item.collections) { collection in
                            LuneGlassNavPill(
                                collection.name,
                                systemImage: "square.grid.2x2",
                                value: AppDestination.collection(id: collection.id)
                            )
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
            Text("Loading details…")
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
                Text(errorMessage ?? "Unable to load item.")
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
        errorMessage = nil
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
                        seasonNumberLabel = season.isSpecials ? "More from Specials" : "More from Season \(season.seasonNumber)"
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
            errorMessage = error.localizedDescription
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
        } catch {}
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
        } catch {}
    }

    private func toggleWatched(_ item: MediaItemDetailDTO) async {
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
            router.notifyLibraryMutation()
            await loadData()
        } catch {}
    }

    private func toggleSeasonEpisodeWatched(_ ep: SeriesEpisodeDTO) async {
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
            router.notifyLibraryMutation()
            await loadData()
        } catch {}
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
                    Text("AUDIO")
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
                    Text("SUBTITLES")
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

    private var videoSummary: String {
        var parts: [String] = []
        if let res = DetailFormatting.resolutionLabel(width: item.videoWidth, height: item.videoHeight) {
            parts.append(res)
        }
        if let codec = item.videoCodec, !codec.isEmpty {
            parts.append(codec.uppercased())
        }
        if let hdr = DetailFormatting.hdrLabel(item.videoHDR) {
            parts.append(hdr)
        } else {
            parts.append("SDR")
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private var audioSummary: String {
        var parts: [String] = []
        if let primary = item.audioTracks.first(where: { $0.isDefault == true }) ?? item.audioTracks.first {
            parts.append(DetailFormatting.languageDisplayName(primary.language))
            parts.append(primary.codec.uppercased())
            if let ch = DetailFormatting.audioChannelsLabel(primary.channels) {
                parts.append(ch)
            }
            if item.audioTracks.count > 1 {
                parts.append("+\(item.audioTracks.count - 1)")
            }
        } else {
            if let codec = item.audioCodec, !codec.isEmpty {
                parts.append(codec.uppercased())
            }
            if let ch = DetailFormatting.audioChannelsLabel(item.audioChannels) {
                parts.append(ch)
            }
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private var fileSummary: String {
        var parts: [String] = []
        if let container = item.container, !container.isEmpty {
            parts.append(container.uppercased())
        }
        if let size = DetailFormatting.fileSizeLabel(item.fileSize) {
            parts.append(size)
        }
        if let bitrate = DetailFormatting.bitrateLabel(item.bitrate) {
            parts.append(bitrate)
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private var subtitleSummary: String {
        guard !item.subtitles.isEmpty else { return "None" }
        var seen = Set<String>()
        var langs: [String] = []
        for sub in item.subtitles {
            let name = DetailFormatting.languageDisplayName(sub.language)
            if seen.insert(name).inserted {
                langs.append(name)
            }
        }
        if langs.count <= 3 {
            return langs.joined(separator: ", ")
        }
        return "\(langs.prefix(3).joined(separator: ", ")) +\(langs.count - 3)"
    }

    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(minimum: 200), alignment: .leading),
                GridItem(.flexible(minimum: 200), alignment: .leading),
            ],
            spacing: 18
        ) {
            specCell(label: "VIDEO", value: videoSummary)
            specCell(label: "AUDIO", value: audioSummary)
            specCell(label: "FILE", value: fileSummary)
            specCell(label: "SUBTITLES", value: subtitleSummary)

            if let edition = item.edition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty {
                specCell(label: "EDITION", value: edition)
            }

            if let releaseGroup = item.releaseGroup, !releaseGroup.isEmpty {
                specCell(label: "RELEASE", value: releaseGroup)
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
