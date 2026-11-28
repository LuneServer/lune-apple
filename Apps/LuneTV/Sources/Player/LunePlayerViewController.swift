import AVFoundation
import AVKit
import SwiftUI
import UIKit
import LuneKit
import LuneUI

/// Native Apple TV `AVPlayerViewController` wrapper providing Siri Remote scrubbing,
/// HDR10 / Dolby Vision display matching, Match Frame Rate, Liquid Glass `contextualActions`
/// for chapter skip (Intro / Outro / Recap), `transportBarCustomMenuItems` for Audio / Subtitles /
/// Quality & Telemetry, and `customInfoViewControllers` for swipe-down Info, Chapters, and Media Info.
public struct LunePlayerViewController: UIViewControllerRepresentable {
    public let controller: PlaybackController
    public let itemDetail: MediaItemDetailDTO?
    public let selectedMaxBitrate: Int64?
    public let artworkFetcher: ArtworkFetcher
    /// Decoded-image RAM cache. `UIHostingController`s don't inherit the SwiftUI environment,
    /// so without passing it on the info tabs re-decode (and fade in) on every open.
    public let artworkProvider: (any LuneArtworkProviding)?
    public let onSelectMaxBitrate: @MainActor (Int64?) -> Void
    /// Skipping credits that run to the end of the media: the host plays the next episode or finishes.
    public let onSkipToEnd: @MainActor (SkipSegment) -> Void
    /// The synced subtitle look, drawn by the overlay and offered in the Subtitles menu.
    public let subtitleStyle: SubtitleStyle
    public let onSelectSubtitleStyle: @MainActor (SubtitleStyle) -> Void
    /// The Up Next screen has shrunk the player into its corner card: no transport bar,
    /// skip pill or subtitles while it shows.
    public let isUpNextShowing: Bool

    public init(
        controller: PlaybackController,
        itemDetail: MediaItemDetailDTO?,
        selectedMaxBitrate: Int64?,
        subtitleStyle: SubtitleStyle,
        isUpNextShowing: Bool = false,
        artworkFetcher: @escaping ArtworkFetcher,
        artworkProvider: (any LuneArtworkProviding)?,
        onSelectMaxBitrate: @escaping @MainActor (Int64?) -> Void,
        onSkipToEnd: @escaping @MainActor (SkipSegment) -> Void,
        onSelectSubtitleStyle: @escaping @MainActor (SubtitleStyle) -> Void
    ) {
        self.controller = controller
        self.itemDetail = itemDetail
        self.selectedMaxBitrate = selectedMaxBitrate
        self.subtitleStyle = subtitleStyle
        self.isUpNextShowing = isUpNextShowing
        self.onSelectSubtitleStyle = onSelectSubtitleStyle
        self.artworkFetcher = artworkFetcher
        self.artworkProvider = artworkProvider
        self.onSelectMaxBitrate = onSelectMaxBitrate
        self.onSkipToEnd = onSkipToEnd
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    public func makeUIViewController(context: Context) -> AVPlayerViewController {
        let playerVC = AVPlayerViewController()
        playerVC.player = controller.player
        playerVC.showsPlaybackControls = !isUpNextShowing
        playerVC.requiresLinearPlayback = false
        playerVC.skippingBehavior = .default
        playerVC.delegate = context.coordinator
        attachSubtitleOverlay(to: playerVC, coordinator: context.coordinator)
        updatePlayerVC(playerVC, coordinator: context.coordinator)
        return playerVC
    }

    public func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        context.coordinator.controller = controller
        if uiViewController.player !== controller.player {
            uiViewController.player = controller.player
        }
        if uiViewController.delegate !== context.coordinator {
            uiViewController.delegate = context.coordinator
        }
        if uiViewController.requiresLinearPlayback {
            uiViewController.requiresLinearPlayback = false
        }
        if uiViewController.showsPlaybackControls == isUpNextShowing {
            uiViewController.showsPlaybackControls = !isUpNextShowing
        }
        attachSubtitleOverlay(to: uiViewController, coordinator: context.coordinator)
        updatePlayerVC(uiViewController, coordinator: context.coordinator)
    }

    @MainActor
    private func updatePlayerVC(_ playerVC: AVPlayerViewController, coordinator: Coordinator) {
        updateExternalMetadata(on: playerVC, coordinator: coordinator)
        updateContextualActions(on: playerVC, coordinator: coordinator)
        updateTransportMenus(on: playerVC, coordinator: coordinator)
        updateCustomInfoTabs(on: playerVC, coordinator: coordinator)
    }

    // MARK: - 0. Subtitle Content Overlay & External Metadata

    @MainActor
    private func attachSubtitleOverlay(to playerVC: AVPlayerViewController, coordinator: Coordinator) {
        guard let overlayContainer = playerVC.contentOverlayView else { return }
        let fallbackVideoSize: CGSize? = {
            if let w = itemDetail?.videoWidth, let h = itemDetail?.videoHeight, w > 0, h > 0 {
                return CGSize(width: CGFloat(w), height: CGFloat(h))
            }
            return nil
        }()
        if let existing = coordinator.subtitleHostingController {
            if existing.view.superview !== overlayContainer {
                existing.view.removeFromSuperview()
                pinOverlayView(existing.view, in: overlayContainer)
            }
            if existing.rootView.controller !== controller
                || existing.rootView.fallbackVideoSize != fallbackVideoSize
                || existing.rootView.style != subtitleStyle
                || existing.rootView.isHidden != isUpNextShowing {
                existing.rootView = PlayerSubtitleOverlayHost(
                    controller: controller,
                    fallbackVideoSize: fallbackVideoSize,
                    style: subtitleStyle,
                    isHidden: isUpNextShowing
                )
            }
            return
        }

        let hosting = UIHostingController(
            rootView: PlayerSubtitleOverlayHost(
                controller: controller,
                fallbackVideoSize: fallbackVideoSize,
                style: subtitleStyle,
                isHidden: isUpNextShowing
            )
        )
        hosting.view.backgroundColor = .clear
        hosting.view.isUserInteractionEnabled = false
        playerVC.addChild(hosting)
        pinOverlayView(hosting.view, in: overlayContainer)
        hosting.didMove(toParent: playerVC)
        coordinator.subtitleHostingController = hosting
    }

    @MainActor
    private func pinOverlayView(_ view: UIView, in container: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    @MainActor
    private func updateExternalMetadata(on playerVC: AVPlayerViewController, coordinator: Coordinator) {
        guard let playerItem = playerVC.player?.currentItem, let detail = itemDetail else { return }
        let itemPtr = ObjectIdentifier(playerItem)
        let signature = MetadataSignature(itemPointer: itemPtr, itemID: detail.id)
        guard coordinator.lastMetadataSignature != signature else { return }
        coordinator.lastMetadataSignature = signature

        var items: [AVMetadataItem] = []

        let titleItem = AVMutableMetadataItem()
        titleItem.identifier = .commonIdentifierTitle
        titleItem.value = detail.title as NSString
        titleItem.extendedLanguageTag = "und"
        items.append(titleItem)

        if detail.kind == "episode", let seriesTitle = detail.seriesTitle, !seriesTitle.isEmpty {
            let code = DetailFormatting.episodeCode(
                season: detail.seasonNumber,
                episode: detail.episodeNumber,
                absolute: detail.absoluteEpisodeNumber
            )
            let subtitleText = [code, seriesTitle].compactMap { $0 }.joined(separator: " · ")
            let subtitleItem = AVMutableMetadataItem()
            subtitleItem.identifier = .iTunesMetadataTrackSubTitle
            subtitleItem.value = subtitleText as NSString
            subtitleItem.extendedLanguageTag = "und"
            items.append(subtitleItem)
        }

        if let overview = detail.overview, !overview.isEmpty {
            let descItem = AVMutableMetadataItem()
            descItem.identifier = .commonIdentifierDescription
            descItem.value = overview as NSString
            descItem.extendedLanguageTag = "und"
            items.append(descItem)
        }

        playerItem.externalMetadata = items
    }

    // MARK: - 1. Contextual Skip Actions (tvOS 15+ Liquid Glass floating pill)

    /// Skip Intro / Recap / Credits pill. While an auto-skip countdown runs it reads
    /// "Skipping Intro in 3" (select skips now) next to a "Watch" action that cancels it.
    /// The Up Next screen replaces it while it is showing.
    @MainActor
    private func updateContextualActions(on playerVC: AVPlayerViewController, coordinator: Coordinator) {
        let state = controller.skipState
        let segment = isUpNextShowing ? nil : state.segment
        let key = segment.map { "\($0.id)-\(state.countdownRemaining.map(String.init) ?? "button")" }
        guard coordinator.lastSkipChapterKey != key else { return }
        coordinator.lastSkipChapterKey = key

        guard let segment else {
            playerVC.contextualActions = []
            return
        }
        let endsPlayback = state.endsPlayback
        let title = state.countdownRemaining.map { segment.countdownLabel($0) } ?? segment.skipLabel
        let skipAction = UIAction(
            title: title,
            image: UIImage(systemName: "forward.end.fill")
        ) { [controller, onSkipToEnd] _ in
            Task { @MainActor in
                if endsPlayback {
                    controller.markSkipHandled(segment)
                    onSkipToEnd(segment)
                } else {
                    await controller.skip(segment)
                }
            }
        }
        if state.countdownRemaining != nil {
            let watchAction = UIAction(title: "Watch", image: UIImage(systemName: "play.fill")) { [controller] _ in
                Task { @MainActor in controller.cancelAutoSkip() }
            }
            playerVC.contextualActions = [skipAction, watchAction]
        } else {
            playerVC.contextualActions = [skipAction]
        }
    }

    // MARK: - 2. Transport Bar Custom Menus (Audio, Subtitles, Quality & Telemetry)

    @MainActor
    private func updateTransportMenus(on playerVC: AVPlayerViewController, coordinator: Coordinator) {
        guard let plan = controller.plan else {
            // Keep existing transport bar menus mounted while renegotiating (e.g. switching
            // quality or audio track) so tvOS doesn't drop focus off the active menu button.
            if controller.status == .idle {
                coordinator.lastMenuSignature = nil
                playerVC.transportBarCustomMenuItems = []
            }
            return
        }

        let signature = MenuSignature(
            sessionID: plan.sessionID,
            audioIndex: controller.selectedAudioIndex,
            subtitleIndex: controller.selectedSubtitleIndex,
            burnIndex: controller.burnSubtitleStreamIndex,
            maxBitrate: selectedMaxBitrate,
            subtitleStyle: subtitleStyle
        )
        guard coordinator.lastMenuSignature != signature else { return }
        coordinator.lastMenuSignature = signature

        var menus: [UIMenuElement] = []

        if !plan.audioTracks.isEmpty {
            let audioActions = plan.audioTracks.map { track -> UIAction in
                let label = formatAudioTrack(track)
                let isSelected = controller.selectedAudioIndex == track.index
                return UIAction(
                    title: label,
                    state: isSelected ? .on : .off
                ) { [controller] _ in
                    Task { @MainActor in
                        await controller.selectAudioTrack(index: track.index)
                    }
                }
            }
            menus.append(
                UIMenu(
                    title: "Audio",
                    image: UIImage(systemName: "waveform"),
                    identifier: UIMenu.Identifier("lune.transport.audio"),
                    children: audioActions
                )
            )
        }

        if !plan.subtitles.isEmpty {
            var subActions: [UIAction] = [
                UIAction(
                    title: "Off",
                    state: controller.selectedSubtitleIndex == nil ? .on : .off
                ) { [controller] _ in
                    Task { @MainActor in
                        await controller.selectSubtitle(index: nil)
                    }
                }
            ]
            for track in plan.subtitles {
                let label = formatSubtitleTrack(track)
                let isSelected = controller.selectedSubtitleIndex == track.index
                subActions.append(
                    UIAction(
                        title: label,
                        state: isSelected ? .on : .off
                    ) { [controller] _ in
                        Task { @MainActor in
                            await controller.selectSubtitle(index: track.index)
                        }
                    }
                )
            }
            menus.append(
                UIMenu(
                    title: "Subtitles",
                    image: UIImage(systemName: "captions.bubble"),
                    identifier: UIMenu.Identifier("lune.transport.subtitles"),
                    children: [
                        UIMenu(options: .displayInline, children: subActions),
                        subtitleStyleMenu(current: subtitleStyle, onSelect: onSelectSubtitleStyle),
                    ]
                )
            )
        }

        let qualityPresets: [(title: String, bitrate: Int64?)] = [
            ("Auto (Original)", nil),
            ("4K · 20 Mbps", 20_000_000),
            ("1080p · 10 Mbps", 10_000_000),
            ("720p · 4 Mbps", 4_000_000),
        ]
        var qualityActions: [UIAction] = qualityPresets.map { preset in
            let isSelected = selectedMaxBitrate == preset.bitrate
            return UIAction(
                title: preset.title,
                state: isSelected ? .on : .off
            ) { [onSelectMaxBitrate] _ in
                Task { @MainActor in
                    onSelectMaxBitrate(preset.bitrate)
                }
            }
        }

        let hwText = plan.hwAccel.map { " · \($0.uppercased())" } ?? ""
        let telemetryAction = UIAction(
            title: "\(plan.modeLabel)\(hwText)",
            image: UIImage(systemName: plan.mode == "direct" ? "checkmark.seal" : "bolt.horizontal"),
            attributes: [.disabled]
        ) { _ in }
        qualityActions.append(telemetryAction)

        menus.append(
            UIMenu(
                title: "Quality",
                image: UIImage(systemName: "slider.horizontal.3"),
                identifier: UIMenu.Identifier("lune.transport.quality"),
                children: qualityActions
            )
        )

        playerVC.transportBarCustomMenuItems = menus
    }

    // MARK: - 3. Swipe-Down Custom Info Tabs (Info, Chapters, Media Info)

    @MainActor
    private func updateCustomInfoTabs(on playerVC: AVPlayerViewController, coordinator: Coordinator) {
        let resolvedChapters = controller.plan?.chapters.isEmpty == false
            ? (controller.plan?.chapters ?? [])
            : (itemDetail?.chapters ?? [])
        let hasChapterThumbnails = resolvedChapters.contains { $0.thumbnailURL?.isEmpty == false }
        let signature = InfoTabsSignature(
            itemID: itemDetail?.id,
            sessionID: controller.plan?.sessionID,
            chapterCount: resolvedChapters.count,
            hasChapterThumbnails: hasChapterThumbnails,
            audioIndex: controller.selectedAudioIndex,
            subtitleIndex: controller.selectedSubtitleIndex,
            burnIndex: controller.burnSubtitleStreamIndex
        )
        guard coordinator.lastInfoSignature != signature else { return }
        coordinator.lastInfoSignature = signature

        guard let detail = itemDetail else {
            playerVC.customInfoViewControllers = []
            return
        }

        var tabs: [UIViewController] = []
        let provider = artworkProvider
        let scale = playerVC.traitCollection.displayScale
        Task { await PlayerInfoTabView.warmPoster(for: detail, provider: provider, displayScale: scale) }
        // AVKit resizes the info panel to each tab's `preferredContentSize`; give every tab the
        // tallest one (Info) and top-align the shorter ones so the panel doesn't jump on left/right.
        let infoHeight: CGFloat = 340
        let chaptersHeight = hasChapterThumbnails
            ? PlayerChaptersTabView.thumbnailTabHeight
            : PlayerChaptersTabView.textTabHeight
        let mediaInfoHeight: CGFloat = 300
        let panelHeight = max(infoHeight, mediaInfoHeight, resolvedChapters.isEmpty ? 0 : chaptersHeight)

        let infoVC = UIHostingController(
            rootView: PlayerInfoTabView(item: detail, plan: controller.plan)
                .frame(height: infoHeight)
                .frame(maxHeight: .infinity, alignment: .top)
                .environment(\.luneArtworkFetcher, artworkFetcher)
                .environment(\.luneArtworkProvider, artworkProvider)
                .preferredColorScheme(.dark)
        )
        infoVC.title = "Info"
        infoVC.view.backgroundColor = .clear
        infoVC.preferredContentSize = CGSize(width: 1920, height: panelHeight)
        tabs.append(infoVC)

        if !resolvedChapters.isEmpty {
            let chaptersVC = UIHostingController(
                rootView: PlayerChaptersTabView(chapters: resolvedChapters) { startMS in
                    Task { @MainActor in
                        await controller.seek(toAbsoluteSeconds: Double(startMS) / 1000.0)
                    }
                }
                .frame(height: chaptersHeight)
                .frame(maxHeight: .infinity, alignment: .top)
                .environment(\.luneArtworkFetcher, artworkFetcher)
                .environment(\.luneArtworkProvider, artworkProvider)
                .preferredColorScheme(.dark)
            )
            chaptersVC.title = "Chapters"
            chaptersVC.view.backgroundColor = .clear
            chaptersVC.preferredContentSize = CGSize(width: 1920, height: panelHeight)
            tabs.append(chaptersVC)
        }

        let mediaInfoVC = UIHostingController(
            rootView: PlayerMediaInfoTabView(
                item: detail,
                plan: controller.plan,
                selectedAudioIndex: controller.selectedAudioIndex,
                selectedSubtitleIndex: controller.selectedSubtitleIndex,
                burnSubtitleStreamIndex: controller.burnSubtitleStreamIndex
            )
            .frame(height: mediaInfoHeight)
            .frame(maxHeight: .infinity, alignment: .top)
            .preferredColorScheme(.dark)
        )
        mediaInfoVC.title = "Media Info"
        mediaInfoVC.view.backgroundColor = .clear
        mediaInfoVC.preferredContentSize = CGSize(width: 1920, height: panelHeight)
        tabs.append(mediaInfoVC)

        playerVC.customInfoViewControllers = tabs
    }

    // MARK: - Formatting Helpers

    private func formatAudioTrack(_ track: AudioTrackDTO) -> String {
        var parts: [String] = [DetailFormatting.languageDisplayName(track.language)]
        if let title = track.title, !title.isEmpty {
            parts.append(title)
        }
        parts.append(track.codec.uppercased())
        if let ch = DetailFormatting.audioChannelsLabel(track.channels) {
            parts.append(ch)
        }
        return parts.joined(separator: " · ")
    }

    private func formatSubtitleTrack(_ track: SubtitleStreamDTO) -> String {
        var base = track.label.isEmpty
            ? DetailFormatting.languageDisplayName(track.language)
            : track.label
        if track.forced == true {
            base += " (Forced)"
        }
        if track.requiresBurnIn == true {
            base += " · Burn-in"
        }
        return base
    }

    // MARK: - Coordinator

    @MainActor
    public final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        var controller: PlaybackController
        var lastSkipChapterKey: String?
        var lastMenuSignature: MenuSignature?
        var lastInfoSignature: InfoTabsSignature?
        var lastMetadataSignature: MetadataSignature?
        var subtitleHostingController: UIHostingController<PlayerSubtitleOverlayHost>?

        init(controller: PlaybackController) {
            self.controller = controller
            super.init()
        }

        public nonisolated func playerViewController(
            _ playerViewController: AVPlayerViewController,
            timeToSeekAfterUserNavigatedFrom oldTime: CMTime,
            to targetTime: CMTime
        ) -> CMTime {
            if targetTime.seconds.isFinite && targetTime.seconds >= 0 {
                let targetSeconds = targetTime.seconds
                MainActor.assumeIsolated {
                    self.controller.handleUserScrub(toLocalSeconds: targetSeconds)
                }
            }
            return targetTime
        }
    }

    struct MetadataSignature: Equatable {
        let itemPointer: ObjectIdentifier
        let itemID: String
    }

    struct MenuSignature: Equatable {
        let sessionID: String?
        let audioIndex: Int?
        let subtitleIndex: Int?
        let burnIndex: Int?
        let maxBitrate: Int64?
        let subtitleStyle: SubtitleStyle
    }

    struct InfoTabsSignature: Equatable {
        let itemID: String?
        let sessionID: String?
        let chapterCount: Int
        let hasChapterThumbnails: Bool
        let audioIndex: Int?
        let subtitleIndex: Int?
        let burnIndex: Int?
    }
}

// MARK: - Content Overlay Subtitle Host

struct PlayerSubtitleOverlayHost: View {
    let controller: PlaybackController
    let fallbackVideoSize: CGSize?
    let style: SubtitleStyle
    var isHidden = false

    var body: some View {
        if !isHidden {
            SubtitleOverlayView(
                cues: controller.activeSubtitleCues,
                videoSize: controller.presentationSize ?? fallbackVideoSize,
                style: style
            )
        }
    }
}

// MARK: - Swipe-Down Info & Chapters Tab Views

struct PlayerInfoTabView: View {
    let item: MediaItemDetailDTO
    let plan: PlaybackPlan?

    static let posterSize = CGSize(width: 180, height: 270)

    static func posterPath(for item: MediaItemDetailDTO) -> String? {
        item.posterURL ?? item.backdropURL
    }

    /// Decodes the poster into the RAM cache at exactly the size this tab draws it, so opening
    /// the panel shows it on the first frame instead of fading in over the dark placeholder.
    static func warmPoster(
        for item: MediaItemDetailDTO,
        provider: (any LuneArtworkProviding)?,
        displayScale: CGFloat
    ) async {
        guard let provider, let path = posterPath(for: item), !path.isEmpty else { return }
        let pixelSize = LuneArtworkImage.pixelSize(forPointSize: posterSize, displayScale: displayScale)
        guard provider.cachedArtwork(for: path, pixelSize: pixelSize, fill: true) == nil else { return }
        _ = await provider.artwork(for: path, pixelSize: pixelSize, fill: true)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            LuneArtworkImage(
                path: Self.posterPath(for: item),
                contentMode: .fill,
                fallbackMarkSize: 40,
                knownSize: Self.posterSize
            )
            .frame(width: Self.posterSize.width, height: Self.posterSize.height)
            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 14) {
                if item.kind == "episode", let seriesTitle = item.seriesTitle, !seriesTitle.isEmpty {
                    let code = DetailFormatting.episodeCode(
                        season: item.seasonNumber,
                        episode: item.episodeNumber,
                        absolute: item.absoluteEpisodeNumber
                    )
                    Text([code, seriesTitle].compactMap { $0 }.joined(separator: " · "))
                        .font(LuneFont.pill)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .luneTabular()
                }

                Text(item.title)
                    .font(LuneFont.sectionTitle)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(2)

                HStack(spacing: 12) {
                    if let rating = item.contentRating, !rating.isEmpty {
                        LuneGlassPill(rating)
                    }
                    if let year = item.year {
                        Text(String(year))
                            .font(LuneFont.cardSubtitle)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .luneTabular()
                    }
                    if let duration = DetailFormatting.durationLabel(ms: item.durationMS) {
                        Text(duration)
                            .font(LuneFont.cardSubtitle)
                            .foregroundStyle(LuneColor.inkSecondary)
                            .luneTabular()
                    }
                }

                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(LuneFont.body)
                        .foregroundStyle(LuneColor.inkSecondary)
                        .lineLimit(4)
                        .lineSpacing(4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 48)
        .padding(.vertical, 28)
    }
}

struct PlayerChaptersTabView: View {
    let chapters: [ChapterInfo]
    let onSelectChapter: (Int64) -> Void

    /// 16:9 still card. Lune's chapter stills are 480 px wide, so on a 4K (@2x) display this
    /// is upscaled ~1.6×; raise the server's still width if they look soft.
    static let thumbnailCardSize = CGSize(width: 384, height: 216)
    /// Tab height for still cards: card + 24 pt vertical padding each side + focus-lift headroom.
    static let thumbnailTabHeight: CGFloat = 286
    /// Tab height for the text-only cards used when no chapter has a still.
    static let textTabHeight: CGFloat = 210

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Same gap as the Home / Search shelves, so a focused (lifted) card keeps clear space.
            LazyHStack(spacing: 36) {
                ForEach(chapters) { chapter in
                    let chapterTitle = chapter.title?.isEmpty == false
                        ? chapter.title!
                        : "Chapter \(chapter.index + 1)"

                    Button {
                        onSelectChapter(chapter.startMS)
                    } label: {
                        if let thumbnailURL = chapter.thumbnailURL, !thumbnailURL.isEmpty {
                            ZStack(alignment: .bottomLeading) {
                                LuneArtworkImage(
                                    path: thumbnailURL,
                                    contentMode: .fill,
                                    alignment: .center,
                                    fallbackMarkSize: 40
                                )
                                .frame(width: Self.thumbnailCardSize.width, height: Self.thumbnailCardSize.height)

                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: Color.black.opacity(0.32), location: 0.42),
                                        .init(color: Color.black.opacity(0.86), location: 1.0),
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
                                        .padding(12)
                                        Spacer(minLength: 0)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(DetailFormatting.timecode(ms: chapter.startMS))
                                        .font(LuneFont.pill)
                                        .foregroundStyle(LuneColor.inkSecondary)
                                        .monospacedDigit()

                                    Text(chapterTitle)
                                        .font(LuneFont.cardTitle)
                                        .foregroundStyle(LuneColor.ink)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(.horizontal, 16)
                                .padding(.bottom, 14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(width: Self.thumbnailCardSize.width, height: Self.thumbnailCardSize.height)
                            .clipShape(RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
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
                            }
                            .padding(20)
                            .frame(width: 290, height: 132, alignment: .topLeading)
                            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
                        }
                    }
                    .buttonStyle(.card)
                    .buttonBorderShape(.roundedRectangle(radius: LuneRadius.md))
                }
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 24)
        }
    }
}

/// Compact, non-scrolling Liquid Glass technical summary strip for `AVPlayerViewController`'s
/// swipe-down "Media Info" tab, hovering cleanly above the playback area.
struct PlayerMediaInfoTabView: View {
    let item: MediaItemDetailDTO
    let plan: PlaybackPlan?
    let selectedAudioIndex: Int?
    let selectedSubtitleIndex: Int?
    let burnSubtitleStreamIndex: Int?

    private var primaryVideoStream: StreamInfo? {
        item.streams.first(where: { $0.type == "video" })
    }

    private var activeAudioTrack: AudioTrackDTO? {
        let tracks = plan?.audioTracks.isEmpty == false ? (plan?.audioTracks ?? []) : item.audioTracks
        if let idx = selectedAudioIndex, let match = tracks.first(where: { $0.index == idx }) {
            return match
        }
        return tracks.first(where: { $0.isDefault == true }) ?? tracks.first
    }

    private var activeSubtitleTrack: SubtitleStreamDTO? {
        let subs = plan?.subtitles.isEmpty == false ? (plan?.subtitles ?? []) : item.subtitles
        guard let idx = selectedSubtitleIndex else { return nil }
        return subs.first(where: { $0.index == idx })
    }

    private var resolutionValue: String {
        let label = DetailFormatting.resolutionLabel(width: item.videoWidth, height: item.videoHeight)
        if let w = item.videoWidth, let h = item.videoHeight, w > 0, h > 0 {
            return label.map { "\($0) (\(w)×\(h))" } ?? "\(w)×\(h)"
        }
        return label ?? "—"
    }

    private var videoCodecValue: String {
        var parts: [String] = []
        if let codec = (primaryVideoStream?.codec ?? item.videoCodec)?.uppercased(), !codec.isEmpty {
            parts.append(codec)
        }
        if let profile = primaryVideoStream?.profile, !profile.isEmpty {
            parts.append(profile)
        }
        if let hdr = DetailFormatting.hdrLabel(primaryVideoStream?.hdr ?? item.videoHDR) {
            parts.append(hdr)
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private var audioSummaryValue: String {
        if let track = activeAudioTrack {
            var parts: [String] = [
                DetailFormatting.languageDisplayName(track.language),
                track.codec.uppercased(),
            ]
            if let ch = DetailFormatting.audioChannelsLabel(track.channels) {
                parts.append(ch)
            }
            return parts.joined(separator: " · ")
        }
        var parts: [String] = []
        if let codec = item.audioCodec?.uppercased(), !codec.isEmpty {
            parts.append(codec)
        }
        if let ch = DetailFormatting.audioChannelsLabel(item.audioChannels) {
            parts.append(ch)
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private var subtitleSummaryValue: String {
        guard let track = activeSubtitleTrack else { return "Off" }
        var base = track.label.isEmpty
            ? DetailFormatting.languageDisplayName(track.language)
            : track.label
        if burnSubtitleStreamIndex != nil || track.requiresBurnIn == true {
            base += " · Burn-in"
        }
        return base
    }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            if let plan {
                compactCard(eyebrow: "PLAYBACK") {
                    HStack(spacing: 10) {
                        Text(plan.modeLabel)
                            .font(LuneFont.cardTitle)
                            .foregroundStyle(plan.mode == "direct" ? LuneColor.healthy : LuneColor.telemetry)
                            .lineLimit(1)
                        if let hw = plan.hwAccel, !hw.isEmpty {
                            LuneTelemetryPill(hw.uppercased())
                        }
                    }

                    // Direct Play sends the file untouched, so per-stream rows would only repeat
                    // the heading. Otherwise `video_copy` / `audio_copy` say whether each stream
                    // keeps its original bitstream (remuxed into a new container) or is re-encoded.
                    if plan.mode != "direct" {
                        specRow("Video", plan.videoCopy ? "Original (remuxed)" : "Transcoded")
                        specRow("Audio", plan.audioCopy ? "Original" : "Transcoded")
                    }
                    if !plan.reason.isEmpty {
                        Text(plan.reason)
                            .font(LuneFont.cardSubtitle)
                            .foregroundStyle(LuneColor.inkMuted)
                            .lineLimit(2)
                    }
                }
            }

            compactCard(eyebrow: "VIDEO") {
                Text(resolutionValue)
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)
                    .luneTabular()
                    .lineLimit(1)

                specRow("Codec", videoCodecValue)
                specRow("Container", item.container?.uppercased() ?? "—")
                specRow("Bitrate", DetailFormatting.bitrateLabel(item.bitrate) ?? "—")
            }

            compactCard(eyebrow: "AUDIO & SUBTITLES") {
                Text(audioSummaryValue)
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)
                    .luneTabular()
                    .lineLimit(1)

                let audioCount = plan?.audioTracks.count ?? item.audioTracks.count
                let subCount = plan?.subtitles.count ?? item.subtitles.count
                specRow("Subtitles", subtitleSummaryValue)
                specRow("Tracks", "\(audioCount) audio · \(subCount) sub")
                if let size = DetailFormatting.fileSizeLabel(item.fileSize) {
                    specRow("File Size", size)
                } else if let group = item.releaseGroup, !group.isEmpty {
                    specRow("Release", group)
                }
            }
        }
        .padding(.horizontal, 48)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func compactCard<Content: View>(
        eyebrow: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow)
                .font(LuneFont.pill)
                .tracking(1.2)
                .foregroundStyle(LuneColor.inkSecondary)

            content()

            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: 244, alignment: .topLeading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: LuneRadius.md, style: .continuous))
    }

    private func specRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(LuneFont.cardSubtitle)
                .foregroundStyle(LuneColor.inkMuted)
                .frame(width: 112, alignment: .leading)
            Text(value)
                .font(LuneFont.cardSubtitle)
                .foregroundStyle(LuneColor.inkSecondary)
                .luneTabular()
                .lineLimit(1)
        }
    }
}
