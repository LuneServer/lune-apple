import AVKit
import SwiftUI
import UIKit
import LuneKit
import LuneUI

/// The Apple Native Player (Settings ▸ Player Engine): `AVPlayerViewController` driven by LuneKit's
/// `PlaybackController`, like the Apple TV fallback. AVKit draws the transport controls, its ✕ (which
/// closes the player), Picture in Picture, AirPlay and Now Playing. Lune adds the rest on top: synced
/// WebVTT subtitles, Audio / Subtitles / Subtitle Style / Quality menus built from the server's plan,
/// the Info sheet, the skip pill with auto-skip, and Up Next (the picture shrinks into a corner card
/// over the next episode, as on Apple TV).
///
/// iOS has no `transportBarCustomMenuItems` or `contextualActions`, so the Lune controls are SwiftUI
/// over the player. They follow AVKit's controls: a tap shows or hides both, and they stay up while
/// paused or while one of their menus is open.
struct NativePlayerView: View {
    let request: PlaybackLaunchRequest

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase

    @State private var controller: PlaybackController?
    @State private var activeItemID: String
    @State private var activeTitle: String?
    @State private var itemDetail: MediaItemDetailDTO?
    @State private var selectedMaxBitrate: Int64?
    /// A style picked in the Subtitles menu, shown at once while it saves.
    @State private var pickedSubtitleStyle: SubtitleStyle?
    @State private var upNextDismissed = false
    /// Seconds left on the Up Next countdown, nil when it isn't running.
    @State private var upNextCountdown: Int?
    /// The file played to the end and Up Next is counting down over its last frame.
    @State private var playbackEnded = false
    @State private var isChromeVisible = true
    @State private var chromeHideTask: Task<Void, Never>?
    @State private var showInfoSheet = false
    /// An Audio & Subtitles or Quality menu is open: the controls stay up under it.
    @State private var isMenuOpen = false
    /// Where Up Next shrinks the picture, measured from the screen and its safe area.
    @State private var upNextLayout = UpNextPictureLayout.standard

    init(request: PlaybackLaunchRequest) {
        self.request = request
        self._activeItemID = State(initialValue: request.itemID)
        self._activeTitle = State(initialValue: request.title)
    }

    private var autoplayNextEnabled: Bool {
        session.currentUser?.preferences.autoplayNext ?? true
    }

    private var subtitleStyle: SubtitleStyle {
        pickedSubtitleStyle ?? session.currentUser?.preferences.effectiveSubtitleStyle ?? .default
    }

    private func autoSkipPolicy(for controller: PlaybackController) -> AutoSkipPolicy {
        AutoSkipPolicy(
            preferences: session.currentUser?.preferences,
            isEpisode: itemDetail?.kind == "episode" || controller.nextEpisode != nil,
            canAdvanceToNext: controller.nextEpisode != nil && autoplayNextEnabled && !upNextDismissed
        )
    }

    /// Up Next's phase (closing credits, or the end of the file), nil while the episode plays
    /// normally. Only with a next episode and Autoplay Next Episode on.
    private func upNextPhase(for controller: PlaybackController) -> UpNextPhase? {
        guard controller.nextEpisode != nil, autoplayNextEnabled, !upNextDismissed else { return nil }
        if playbackEnded { return .ended }
        return controller.isInClosingCredits ? .credits : nil
    }

    /// A credits auto-skip countdown (5 s) replaces the slower Up Next one.
    private func upNextDisplayedSeconds(for controller: PlaybackController) -> Int? {
        if controller.skipState.endsPlayback, let remaining = controller.skipState.countdownRemaining {
            return remaining
        }
        return nil
    }

    private func videoSize(for controller: PlaybackController) -> CGSize? {
        if let size = controller.presentationSize { return size }
        if let width = itemDetail?.videoWidth, let height = itemDetail?.videoHeight, width > 0, height > 0 {
            return CGSize(width: CGFloat(width), height: CGFloat(height))
        }
        return nil
    }

    private func resolvedChapters(for controller: PlaybackController) -> [ChapterInfo] {
        if let chapters = controller.plan?.chapters, !chapters.isEmpty { return chapters }
        return itemDetail?.chapters ?? []
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let controller {
                let phase = upNextPhase(for: controller)

                if phase != nil, let nextEpisode = controller.nextEpisode {
                    UpNextBackdrop(nextEpisode: nextEpisode)
                }

                NativePlayerSurface(
                    controller: controller,
                    itemDetail: itemDetail,
                    subtitleStyle: subtitleStyle,
                    isUpNextShowing: phase != nil,
                    onTap: toggleChrome
                )
                .upNextPicture(isActive: phase != nil, videoSize: videoSize(for: controller), layout: upNextLayout)
                .ignoresSafeArea()
                .onChange(of: autoSkipPolicy(for: controller), initial: true) { _, policy in
                    controller.autoSkipPolicy = policy
                }
                .onChange(of: controller.skipState) { _, state in
                    // The controller auto-skips in-media segments itself; credits that end the
                    // media need the host (next episode / finish).
                    if state.shouldSkipNow, state.endsPlayback, let segment = state.segment {
                        Task { await skipToEnd(segment, with: controller) }
                    }
                }

                if isChromeVisible && phase == nil {
                    chrome(controller)
                        .transition(.opacity)
                }

                if phase == nil, let segment = controller.skipState.segment {
                    skipPill(segment, with: controller)
                }

                if let phase, let nextEpisode = controller.nextEpisode {
                    PlayerUpNextOverlay(
                        next: nextEpisode,
                        phase: phase,
                        countdown: $upNextCountdown,
                        isDismissed: { upNextDismissed },
                        displayedSeconds: upNextDisplayedSeconds(for: controller),
                        countdownTotal: upNextDisplayedSeconds(for: controller) == nil
                            ? phase.countdownSeconds
                            : SkipSegmentTracker.countdownSeconds,
                        onPlayNext: { Task { await playNextEpisode(nextEpisode, with: controller) } },
                        onDismiss: { dismissUpNext(phase, with: controller) }
                    )
                    .onDisappear { upNextCountdown = nil }
                }

                statusOverlay(for: controller)
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
        .onGeometryChange(for: UpNextPictureLayout.self) { proxy in
            UpNextPictureLayout.touch(safeAreaSize: proxy.size, safeArea: proxy.safeAreaInsets)
        } action: { upNextLayout = $0 }
        .preferredColorScheme(.dark)
        .statusBarHidden(!isChromeVisible)
        .persistentSystemOverlays(isChromeVisible ? .automatic : .hidden)
        .onAppear {
            OrientationLock.lockLandscapeForPlayback()
            scheduleChromeAutoHide()
        }
        .onDisappear {
            chromeHideTask?.cancel()
            controller?.stop()
            OrientationLock.restore()
            // AVKit's ✕ dismisses the cover itself: clear the request and refresh the library too.
            if router.activePlayback?.id == request.id {
                router.dismissPlayback()
            }
        }
        .task(id: request.id) {
            await startInitialPlayback()
        }
        .onChange(of: controller?.status) { _, newStatus in
            guard let newStatus, let controller else { return }
            switch newStatus {
            case .ended:
                if controller.nextEpisode != nil, autoplayNextEnabled, !upNextDismissed {
                    // Up Next counts down over the last frame, then plays the next episode.
                    playbackEnded = true
                } else {
                    close()
                }
            case .paused:
                chromeHideTask?.cancel()
                withAnimation(.easeOut(duration: 0.2)) { isChromeVisible = true }
            case .playing:
                scheduleChromeAutoHide()
            default:
                break
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app (Picture in Picture or background audio keeps playing): save the spot.
            if phase == .background, let controller {
                Task { await controller.syncProgress() }
            }
        }
        .sheet(isPresented: $showInfoSheet, onDismiss: scheduleChromeAutoHide) {
            if let detail = itemDetail, let controller {
                PlayerInfoSheet(
                    item: detail,
                    plan: controller.plan,
                    chapters: resolvedChapters(for: controller),
                    currentTime: controller.currentTimeSec,
                    onSelectChapter: { chapter in
                        Task { await controller.seek(toAbsoluteSeconds: Double(chapter.startMS) / 1000.0) }
                    }
                )
            }
        }
        .onChange(of: showInfoSheet) { _, isOpen in
            if isOpen { chromeHideTask?.cancel() }
        }
    }

    // MARK: - Lune Controls

    /// Info, Audio & Subtitles and Quality, centred in AVKit's top row between its ✕ / Picture in
    /// Picture buttons and the volume button. AVKit's ✕ closes the player (see `onDisappear`).
    private func chrome(_ controller: PlaybackController) -> some View {
        VStack {
            HStack {
                Spacer(minLength: 0)
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        if itemDetail != nil {
                            Button {
                                showInfoSheet = true
                            } label: {
                                PlayerHUDIcon(systemImage: "info.circle")
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .accessibilityLabel("Info")
                        }

                        if let plan = controller.plan, !plan.audioTracks.isEmpty || !plan.subtitles.isEmpty {
                            tracksMenu(plan: plan, controller: controller)
                        }

                        qualityMenu(controller: controller)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 24)
            Spacer()
        }
    }

    private func tracksMenu(plan: PlaybackPlan, controller: PlaybackController) -> some View {
        Menu {
            Group {
                if !plan.audioTracks.isEmpty {
                    Section("Audio") {
                        ForEach(plan.audioTracks, id: \.index) { track in
                            checkButton(DetailTrackLabels.audio(track), isOn: controller.selectedAudioIndex == track.index) {
                                Task { await controller.selectAudioTrack(index: track.index) }
                            }
                        }
                    }
                }
                if !plan.subtitles.isEmpty {
                    Section("Subtitles") {
                        checkButton("Off", isOn: controller.selectedSubtitleIndex == nil) {
                            Task { await controller.selectSubtitle(index: nil) }
                        }
                        ForEach(plan.subtitles, id: \.index) { track in
                            checkButton(DetailTrackLabels.subtitle(track), isOn: controller.selectedSubtitleIndex == track.index) {
                                Task { await controller.selectSubtitle(index: track.index) }
                            }
                        }
                    }
                    PlayerSubtitleStyleMenu(current: subtitleStyle, onSelect: selectSubtitleStyle)
                }
            }
            .onPlayerMenuPresence(menuPresenceChanged)
        } label: {
            PlayerHUDIcon(systemImage: controller.selectedSubtitleIndex == nil ? "captions.bubble" : "captions.bubble.fill")
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel("Audio & Subtitles")
        .accessibilityIdentifier("lune.player.tracks")
    }

    private func qualityMenu(controller: PlaybackController) -> some View {
        Menu {
            Group {
                Section("Quality") {
                    ForEach(PlayerQualityPreset.all, id: \.title) { preset in
                        checkButton(preset.title, isOn: selectedMaxBitrate == preset.bitrate) {
                            changeQuality(preset.bitrate, with: controller)
                        }
                    }
                }
                if let plan = controller.plan {
                    let hardware = plan.hwAccel.map { " · \($0.uppercased())" } ?? ""
                    Section {
                        Label("\(plan.modeLabel)\(hardware)", systemImage: plan.mode == "direct" ? "checkmark.seal" : "bolt.horizontal")
                    }
                }
            }
            .onPlayerMenuPresence(menuPresenceChanged)
        } label: {
            PlayerHUDIcon(systemImage: "slider.horizontal.3")
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel("Quality")
    }

    private func checkButton(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        PlayerCheckButton(title: title, isOn: isOn) {
            action()
            scheduleChromeAutoHide()
        }
    }

    private func skipPill(_ segment: SkipSegment, with controller: PlaybackController) -> some View {
        let state = controller.skipState
        let label = state.countdownRemaining.map { segment.countdownLabel($0) } ?? segment.skipLabel
        return PlayerSkipPill(
            label: label,
            isCountingDown: state.countdownRemaining != nil,
            // Clear of AVKit's title, scrubber and speed button while they show.
            bottomPadding: isChromeVisible ? 136 : 28,
            onSkip: {
                if state.endsPlayback {
                    Task { await skipToEnd(segment, with: controller) }
                } else {
                    Task { await controller.skip(segment) }
                }
            },
            onKeepWatching: { controller.cancelAutoSkip() }
        )
        .animation(.easeOut(duration: 0.2), value: isChromeVisible)
    }

    // MARK: - Status Overlays

    @ViewBuilder
    private func statusOverlay(for controller: PlaybackController) -> some View {
        switch controller.status {
        case .loading where controller.plan == nil:
            // Once a stream is attached AVKit shows its own buffering spinner.
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .allowsHitTesting(false)
        case .failed(let message):
            PlayerErrorCard(
                title: "Playback Error",
                message: message,
                onRetry: {
                    Task {
                        await controller.load(
                            itemID: activeItemID,
                            startPositionMS: Int64(controller.currentTimeSec * 1000.0),
                            audioStreamIndex: controller.selectedAudioIndex,
                            subtitleIndex: controller.selectedSubtitleIndex,
                            burnSubtitleStreamIndex: controller.burnSubtitleStreamIndex,
                            maxBitrate: selectedMaxBitrate
                        )
                    }
                },
                onClose: close
            )
        case .stoppedByAdmin:
            PlayerErrorCard(
                title: "Playback Stopped",
                message: "This stream was stopped by a server administrator.",
                onRetry: nil,
                onClose: close
            )
        default:
            EmptyView()
        }
    }

    // MARK: - Actions

    private func toggleChrome() {
        withAnimation(.easeOut(duration: 0.2)) { isChromeVisible.toggle() }
        if isChromeVisible { scheduleChromeAutoHide() }
    }

    /// Hides the Lune controls with AVKit's (about 3 s after the last touch) while playing.
    private func scheduleChromeAutoHide() {
        chromeHideTask?.cancel()
        chromeHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !showInfoSheet, !isMenuOpen, controller?.status == .playing else { return }
            withAnimation(.easeOut(duration: 0.3)) { isChromeVisible = false }
        }
    }

    private func menuPresenceChanged(_ isOpen: Bool) {
        isMenuOpen = isOpen
        if isOpen {
            chromeHideTask?.cancel()
        } else {
            scheduleChromeAutoHide()
        }
    }

    private func selectSubtitleStyle(_ style: SubtitleStyle) {
        pickedSubtitleStyle = style
        scheduleChromeAutoHide()
        Task { await session.saveSubtitleStyle(style) }
    }

    private func changeQuality(_ bitrate: Int64?, with controller: PlaybackController) {
        guard bitrate != selectedMaxBitrate else { return }
        selectedMaxBitrate = bitrate
        let positionMS = Int64(controller.currentTimeSec * 1000.0)
        Task {
            await controller.load(
                itemID: activeItemID,
                startPositionMS: positionMS,
                audioStreamIndex: controller.selectedAudioIndex,
                subtitleIndex: controller.selectedSubtitleIndex,
                burnSubtitleStreamIndex: controller.burnSubtitleStreamIndex,
                maxBitrate: bitrate
            )
        }
    }

    private func close() {
        controller?.stop()
        router.dismissPlayback()
    }

    /// Watch credits: the episode plays on. After the end of the file there is nothing left to
    /// watch, so the player closes.
    private func dismissUpNext(_ phase: UpNextPhase, with controller: PlaybackController) {
        upNextDismissed = true
        upNextCountdown = nil
        controller.cancelAutoSkip()
        if phase == .ended {
            close()
        }
    }

    /// Credits that run to the end were skipped (by the viewer or by auto-skip).
    private func skipToEnd(_ segment: SkipSegment, with controller: PlaybackController) async {
        controller.markSkipHandled(segment)
        if let next = controller.nextEpisode, !upNextDismissed {
            await playNextEpisode(next, with: controller)
        } else {
            // Seeking to the end lets the `.ended` handler finish (or autoplay) as usual.
            await controller.skip(segment)
        }
    }

    private func startInitialPlayback() async {
        let activeController: PlaybackController
        if let existing = controller {
            activeController = existing
        } else {
            let created = PlaybackController(client: session.client)
            controller = created
            activeController = created
        }

        activeItemID = request.itemID
        activeTitle = request.title
        selectedMaxBitrate = session.currentUser?.preferences.maxBitrate
        upNextDismissed = false
        upNextCountdown = nil
        playbackEnded = false

        async let detailFetch: MediaItemDetailDTO? = try? await session.client.itemDetail(id: request.itemID)
        await activeController.load(
            itemID: request.itemID,
            startPositionMS: request.startPositionMs,
            audioStreamIndex: request.audioStreamIndex,
            subtitleIndex: request.subtitleID.flatMap(Int.init),
            burnSubtitleStreamIndex: request.burnSubtitleStreamIndex,
            maxBitrate: selectedMaxBitrate
        )
        // A nil index means "the server's pick", so an explicit Off is applied after load.
        if request.subtitleID == PlaybackLaunchRequest.subtitlesOffID {
            await activeController.selectSubtitle(index: nil)
        }
        if let loaded = await detailFetch {
            itemDetail = loaded
            if activeTitle == nil { activeTitle = loaded.title }
        }
    }

    private func playNextEpisode(_ next: MediaItemSummaryDTO, with controller: PlaybackController) async {
        upNextDismissed = false
        upNextCountdown = nil
        playbackEnded = false
        activeItemID = next.id
        activeTitle = next.title
        itemDetail = nil

        async let detailFetch: MediaItemDetailDTO? = try? await session.client.itemDetail(id: next.id)
        await controller.load(itemID: next.id, startPositionMS: 0, maxBitrate: selectedMaxBitrate)
        if let loaded = await detailFetch {
            itemDetail = loaded
        }
    }
}

// MARK: - AVPlayerViewController Surface

/// `AVPlayerViewController` with the synced WebVTT subtitles in its content overlay (between the
/// video and AVKit's controls) and the Now Playing title, episode line and overview.
private struct NativePlayerSurface: UIViewControllerRepresentable {
    let controller: PlaybackController
    let itemDetail: MediaItemDetailDTO?
    let subtitleStyle: SubtitleStyle
    /// Up Next has shrunk the picture into its corner card: no transport controls or subtitles.
    let isUpNextShowing: Bool
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, onTap: onTap)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let playerVC = AVPlayerViewController()
        playerVC.player = controller.player
        playerVC.delegate = context.coordinator
        playerVC.allowsPictureInPicturePlayback = true
        playerVC.canStartPictureInPictureAutomaticallyFromInline = true
        playerVC.updatesNowPlayingInfoCenter = true
        playerVC.entersFullScreenWhenPlaybackBegins = false
        playerVC.exitsFullScreenWhenPlaybackEnds = false
        playerVC.showsPlaybackControls = !isUpNextShowing

        // Follows AVKit's own tap-to-toggle so the Lune controls show and hide with it.
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        playerVC.view.addGestureRecognizer(tap)

        attachSubtitleOverlay(to: playerVC, coordinator: context.coordinator)
        context.coordinator.observeTimeJumps()
        updateMetadata(on: playerVC, coordinator: context.coordinator)
        return playerVC
    }

    func updateUIViewController(_ playerVC: AVPlayerViewController, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.onTap = onTap
        if playerVC.player !== controller.player {
            playerVC.player = controller.player
            context.coordinator.observeTimeJumps()
        }
        if playerVC.showsPlaybackControls == isUpNextShowing {
            playerVC.showsPlaybackControls = !isUpNextShowing
        }
        attachSubtitleOverlay(to: playerVC, coordinator: context.coordinator)
        updateMetadata(on: playerVC, coordinator: context.coordinator)
    }

    static func dismantleUIViewController(_ playerVC: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.stopObservingTimeJumps()
    }

    private var overlay: NativeSubtitleOverlayHost {
        let fallbackVideoSize: CGSize? = {
            if let width = itemDetail?.videoWidth, let height = itemDetail?.videoHeight, width > 0, height > 0 {
                return CGSize(width: CGFloat(width), height: CGFloat(height))
            }
            return nil
        }()
        return NativeSubtitleOverlayHost(
            controller: controller,
            fallbackVideoSize: fallbackVideoSize,
            style: subtitleStyle,
            isHidden: isUpNextShowing
        )
    }

    private func attachSubtitleOverlay(to playerVC: AVPlayerViewController, coordinator: Coordinator) {
        guard let container = playerVC.contentOverlayView else { return }
        if let hosting = coordinator.subtitleHost {
            if hosting.view.superview !== container {
                hosting.view.removeFromSuperview()
                pin(hosting.view, in: container)
            }
            hosting.rootView = overlay
            return
        }
        let hosting = UIHostingController(rootView: overlay)
        hosting.view.backgroundColor = .clear
        hosting.view.isUserInteractionEnabled = false
        playerVC.addChild(hosting)
        pin(hosting.view, in: container)
        hosting.didMove(toParent: playerVC)
        coordinator.subtitleHost = hosting
    }

    private func pin(_ view: UIView, in container: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    /// Title, "S01E02 · Series" and overview for AVKit's title view and the Now Playing card.
    private func updateMetadata(on playerVC: AVPlayerViewController, coordinator: Coordinator) {
        guard let playerItem = playerVC.player?.currentItem, let detail = itemDetail else { return }
        let signature = "\(ObjectIdentifier(playerItem))-\(detail.id)"
        guard coordinator.metadataSignature != signature else { return }
        coordinator.metadataSignature = signature
        playerItem.externalMetadata = PlayerExternalMetadata.items(for: detail)
    }

    @MainActor
    final class Coordinator: NSObject, AVPlayerViewControllerDelegate, UIGestureRecognizerDelegate {
        var controller: PlaybackController
        var onTap: () -> Void
        var subtitleHost: UIHostingController<NativeSubtitleOverlayHost>?
        var metadataSignature: String?
        private var timeJumpObserver: NSObjectProtocol?

        init(controller: PlaybackController, onTap: @escaping () -> Void) {
            self.controller = controller
            self.onTap = onTap
        }

        @objc func handleTap() {
            onTap()
        }

        nonisolated func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        /// AVKit's scrubber seeks the `AVPlayer` directly: tell the controller so the timeline,
        /// chapters, skip state and embedded subtitles follow at once (the tvOS delegate
        /// `timeToSeekAfterUserNavigatedFrom` isn't available on iOS).
        func observeTimeJumps() {
            stopObservingTimeJumps()
            timeJumpObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.timeJumpedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                // Only the item's identity crosses into the main actor, not the notification.
                guard let jumpedItem = notification.object as? AVPlayerItem else { return }
                let jumpedItemID = ObjectIdentifier(jumpedItem)
                MainActor.assumeIsolated {
                    guard let self,
                          let item = self.controller.player.currentItem,
                          ObjectIdentifier(item) == jumpedItemID else { return }
                    let seconds = item.currentTime().seconds
                    guard seconds.isFinite else { return }
                    self.controller.handleUserScrub(toLocalSeconds: seconds)
                }
            }
        }

        func stopObservingTimeJumps() {
            if let timeJumpObserver {
                NotificationCenter.default.removeObserver(timeJumpObserver)
            }
            timeJumpObserver = nil
        }

        // Picture in Picture keeps this full-screen player presented, so the interface is
        // already there when PiP returns.
        nonisolated func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(
            _ playerViewController: AVPlayerViewController
        ) -> Bool {
            false
        }

        nonisolated func playerViewController(
            _ playerViewController: AVPlayerViewController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }
    }
}

/// WebVTT cues for the active subtitle track, sized for iPhone and iPad.
private struct NativeSubtitleOverlayHost: View {
    let controller: PlaybackController
    let fallbackVideoSize: CGSize?
    let style: SubtitleStyle
    let isHidden: Bool

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if !isHidden {
            let isRegular = sizeClass == .regular
            SubtitleOverlayView(
                cues: controller.activeSubtitleCues,
                videoSize: controller.presentationSize ?? fallbackVideoSize,
                style: style,
                baseFontSize: isRegular ? 30 : 22,
                horizontalPadding: isRegular ? 64 : 32,
                bottomMargin: isRegular ? 32 : 20
            )
        }
    }
}
