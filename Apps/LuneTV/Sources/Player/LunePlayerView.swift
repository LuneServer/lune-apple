import SwiftUI
import LuneKit
import LuneUI

/// Full-viewport Apple TV playback experience combining native `AVPlayerViewController`,
/// WebVTT `SubtitleOverlayView`, Liquid Glass `UpNextOverlayView`, loading/buffering glass HUD,
/// and clean error recovery.
public struct LunePlayerView: View {
    public let request: PlaybackLaunchRequest

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together
    @Environment(\.luneArtworkFetcher) private var artworkFetcher
    @Environment(\.luneArtworkProvider) private var artworkProvider

    @State private var controller: PlaybackController?
    @State private var activeItemID: String
    @State private var activeTitle: String?
    @State private var itemDetail: MediaItemDetailDTO?
    @State private var detailTask: Task<MediaItemDetailDTO?, Never>?
    @State private var selectedMaxBitrate: Int64?
    /// A style picked in the transport bar's Subtitles menu, shown at once while it saves.
    @State private var pickedSubtitleStyle: SubtitleStyle?
    @State private var upNextDismissed = false
    /// Seconds left on the Up Next countdown, nil when it isn't running.
    @State private var upNextCountdown: Int?
    /// The file played to the end and Up Next is counting down over its last frame.
    @State private var playbackEnded = false
    /// Pulled onto Up Next's Play next when it appears, out of the transport bar.
    @FocusState private var upNextFocus: UpNextOverlayView.Focus?
    @FocusState private var cardFocus: CardFocus?

    private enum CardFocus: Hashable {
        case retry
        case close
    }

    public init(request: PlaybackLaunchRequest) {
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

    /// The Up Next screen's phase (closing credits, or the end of the file), nil while the
    /// episode plays full screen. Only with a next episode and Autoplay Next Episode on.
    private func upNextPhase(for controller: PlaybackController) -> UpNextPhase? {
        guard controller.nextEpisode != nil, autoplayNextEnabled, !upNextDismissed,
              !controller.status.isStoppedForGood else { return nil }
        if playbackEnded { return .ended }
        return controller.isInClosingCredits ? .credits : nil
    }

    /// A credits auto-skip countdown (5 s) replaces the slower Up Next one.
    private func upNextDisplayedCountdown(
        for controller: PlaybackController,
        phase: UpNextPhase
    ) -> (seconds: Int?, total: Int) {
        if controller.skipState.endsPlayback, let remaining = controller.skipState.countdownRemaining {
            return (remaining, SkipSegmentTracker.countdownSeconds)
        }
        return (upNextCountdown, phase.countdownSeconds)
    }

    /// Watch credits: the episode goes back full screen and plays on. After the end of the
    /// file (Cancel) there is nothing left to watch, so the player closes.
    private func dismissUpNext(_ phase: UpNextPhase, with controller: PlaybackController) {
        upNextDismissed = true
        upNextCountdown = nil
        controller.cancelAutoSkip()
        if phase == .ended {
            router.dismissPlayback(afterSaving: controller.stop())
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

    /// The engine picked when this player opened; it never changes underneath a playing item
    /// (e.g. when a Watch Together room ends).
    @State private var usesAetherEngine: Bool?

    public var body: some View {
        // Watch Together syncs through the Lune (Aether) player, whatever the engine preference.
        let aether = usesAetherEngine ?? (PlayerEnginePreference.current == .aether || together.activeSession != nil)
        Group {
            if aether {
                AetherPlayerView(request: request)
            } else {
                nativePlayerBody
            }
        }
        .onAppear {
            if usesAetherEngine == nil { usesAetherEngine = aether }
        }
    }

    private var nativePlayerBody: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if let controller {
                let upNextPhase = upNextPhase(for: controller)

                if upNextPhase != nil, let nextEpisode = controller.nextEpisode {
                    UpNextBackdrop(nextEpisode: nextEpisode)
                }

                LunePlayerViewController(
                    controller: controller,
                    itemDetail: itemDetail,
                    selectedMaxBitrate: selectedMaxBitrate,
                    subtitleStyle: subtitleStyle,
                    isUpNextShowing: upNextPhase != nil,
                    artworkFetcher: artworkFetcher,
                    artworkProvider: artworkProvider,
                    onSelectMaxBitrate: { bitrate in
                        selectedMaxBitrate = bitrate
                        let posMS = Int64(controller.currentTimeSec * 1000.0)
                        Task {
                            await controller.load(
                                itemID: activeItemID,
                                startPositionMS: posMS,
                                audioStreamIndex: controller.selectedAudioIndex,
                                subtitleIndex: controller.selectedSubtitleIndex,
                                burnSubtitleStreamIndex: controller.burnSubtitleStreamIndex,
                                maxBitrate: bitrate
                            )
                        }
                    },
                    onSkipToEnd: { segment in
                        Task { await skipToEnd(segment, with: controller) }
                    },
                    onSelectSubtitleStyle: { style in
                        pickedSubtitleStyle = style
                        Task { await session.saveSubtitleStyle(style) }
                    }
                )
                .upNextPicture(isActive: upNextPhase != nil, videoSize: controller.presentationSize)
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

                // Up Next: the next episode's details while this one plays on in the corner card.
                if let upNextPhase, let nextEpisode = controller.nextEpisode {
                    let countdown = upNextDisplayedCountdown(for: controller, phase: upNextPhase)
                    UpNextOverlayView(
                        nextEpisode: nextEpisode,
                        phase: upNextPhase,
                        countdownSeconds: countdown.seconds,
                        countdownTotal: countdown.total,
                        focus: $upNextFocus,
                        onPlayNow: {
                            Task { await playNextEpisode(nextEpisode, with: controller) }
                        },
                        onDismiss: {
                            dismissUpNext(upNextPhase, with: controller)
                        }
                    )
                    .onAppear {
                        // Focus is in AVPlayerViewController; move it once the screen is in place.
                        Task { @MainActor in upNextFocus = .playNow }
                    }
                    .onDisappear {
                        upNextCountdown = nil
                    }
                    .task(id: "\(nextEpisode.id)-\(upNextPhase)") {
                        upNextCountdown = UpNextTiming.startingCountdown(for: upNextPhase, current: upNextCountdown)
                        while let remaining = upNextCountdown, remaining > 0 {
                            try? await Task.sleep(for: .seconds(1))
                            if Task.isCancelled || upNextDismissed { return }
                            upNextCountdown = remaining - 1
                        }
                        if !Task.isCancelled && !upNextDismissed {
                            // Not awaited here: loading the next episode clears
                            // `controller.nextEpisode`, which removes this screen and cancels its
                            // task, and a cancelled task aborts the playback request ("cancelled").
                            Task { await playNextEpisode(nextEpisode, with: controller) }
                        }
                    }
                }

                statusOverlay(for: controller)
            } else {
                loadingGlassHUD(message: "Preparing playback…")
            }
        }
        .preferredColorScheme(.dark)
        .task(id: request.id) {
            await startInitialPlayback()
        }
        .onDisappear {
            detailTask?.cancel()
            detailTask = nil
            controller?.stop()
        }
        .onChange(of: controller?.status) { _, newStatus in
            guard let newStatus, let controller else { return }
            if newStatus == .ended {
                if controller.nextEpisode != nil, autoplayNextEnabled, !upNextDismissed {
                    // Up Next counts down over the last frame, then plays the next episode.
                    playbackEnded = true
                } else {
                    router.dismissPlayback(afterSaving: controller.stop())
                }
            }
        }
    }

    @ViewBuilder
    private func statusOverlay(for controller: PlaybackController) -> some View {
        switch controller.status {
        case .loading:
            // Once a stream plan is attached, AVPlayerViewController displays tvOS's own
            // native centered loading/buffering spinner — avoid overlapping a second HUD.
            if controller.plan == nil {
                loadingGlassHUD(message: activeTitle ?? "Starting playback…")
            }
        case .buffering:
            EmptyView()
        case .failed(let message):
            errorRecoveryCard(
                title: "Couldn’t play this",
                message: message,
                canRetry: true,
                controller: controller
            )
        case .stoppedByAdmin:
            errorRecoveryCard(
                title: "Playback stopped",
                message: "The person who runs this server stopped it.",
                canRetry: false,
                controller: controller
            )
        default:
            EmptyView()
        }
    }

    private func loadingGlassHUD(message: String) -> some View {
        LuneGlassCard(cornerRadius: LuneRadius.lg, padding: 32) {
            HStack(spacing: 20) {
                ProgressView()
                    .tint(LuneColor.ink)
                Text(message)
                    .font(LuneFont.cardTitle)
                    .foregroundStyle(LuneColor.ink)
                    .lineLimit(1)
            }
        }
        .allowsHitTesting(false)
    }

    private func errorRecoveryCard(
        title: String,
        message: String,
        canRetry: Bool,
        controller: PlaybackController
    ) -> some View {
        LuneGlassCard(cornerRadius: LuneRadius.hero, padding: 44) {
            VStack(spacing: 22) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(LuneColor.warning)

                Text(title)
                    .font(LuneFont.sectionTitle)
                    .foregroundStyle(LuneColor.ink)

                Text(message)
                    .font(LuneFont.body)
                    .foregroundStyle(LuneColor.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 640)

                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 16) {
                        if canRetry {
                            LunePrimaryButton("Try again", systemImage: "arrow.clockwise") {
                                Task {
                                    await controller.retry()
                                }
                            }
                            .focused($cardFocus, equals: .retry)
                        }

                        LuneSecondaryGlassButton("Close", minHeight: 60) {
                            router.dismissPlayback(afterSaving: controller.stop())
                        }
                        .focused($cardFocus, equals: .close)
                    }
                }
                .padding(.top, 8)
            }
        }
        .focusSection()
        .onAppear {
            let target: CardFocus = canRetry ? .retry : .close
            Task { @MainActor in cardFocus = target }
        }
    }

    // MARK: - Lifecycle Helpers

    private func startInitialPlayback() async {
        let activeController: PlaybackController
        if let existing = controller {
            activeController = existing
        } else {
            let created = PlaybackController(client: session.client)
            controller = created
            activeController = created
        }

        activeController.isAdmin = session.currentUser?.isAdmin == true
        activeController.resolveAlreadyWatched = { id in
            guard activeItemID == id, let loaded = await detailTask?.value else { return nil }
            return loaded.progress?.completed == true
        }
        activeItemID = request.itemID
        activeTitle = request.title
        selectedMaxBitrate = session.currentUser?.preferences.maxBitrate
        upNextDismissed = false
        upNextCountdown = nil
        playbackEnded = false

        let parsedSubIndex = request.subtitleID.flatMap(Int.init)

        detailTask?.cancel()
        let fetchTask = Task { [client = session.client, id = request.itemID] in
            try? await client.itemDetail(id: id)
        }
        detailTask = fetchTask
        await activeController.load(
            itemID: request.itemID,
            startPositionMS: request.startPositionMs,
            audioStreamIndex: request.audioStreamIndex,
            subtitleIndex: parsedSubIndex,
            burnSubtitleStreamIndex: request.burnSubtitleStreamIndex,
            maxBitrate: selectedMaxBitrate
        )
        // A nil index means "the server's pick", so an explicit Off is applied after load.
        if request.subtitleID == PlaybackLaunchRequest.subtitlesOffID {
            await activeController.selectSubtitle(index: nil)
        }
        if let loaded = await fetchTask.value, activeItemID == request.itemID {
            itemDetail = loaded
            activeController.noteOpened(alreadyWatched: loaded.progress?.completed == true)
            if activeTitle == nil {
                activeTitle = loaded.title
            }
        }
    }

    private func playNextEpisode(_ next: MediaItemSummaryDTO, with controller: PlaybackController) async {
        upNextDismissed = false
        upNextCountdown = nil
        playbackEnded = false
        activeItemID = next.id
        activeTitle = next.title
        itemDetail = nil

        detailTask?.cancel()
        let fetchTask = Task { [client = session.client, id = next.id] in
            try? await client.itemDetail(id: id)
        }
        detailTask = fetchTask
        await controller.load(
            itemID: next.id,
            startPositionMS: 0,
            maxBitrate: selectedMaxBitrate
        )
        if let loaded = await fetchTask.value, activeItemID == next.id {
            itemDetail = loaded
            controller.noteOpened(alreadyWatched: loaded.progress?.completed == true)
        }
    }
}
