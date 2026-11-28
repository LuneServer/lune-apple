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
    @Environment(\.luneArtworkFetcher) private var artworkFetcher
    @Environment(\.luneArtworkProvider) private var artworkProvider

    @State private var controller: PlaybackController?
    @State private var activeItemID: String
    @State private var activeTitle: String?
    @State private var itemDetail: MediaItemDetailDTO?
    @State private var selectedMaxBitrate: Int64?
    /// A style picked in the transport bar's Subtitles menu, shown at once while it saves.
    @State private var pickedSubtitleStyle: SubtitleStyle?
    @State private var upNextDismissed = false
    @State private var upNextCountdown: Int = 10
    /// Pulled onto the Up Next card's Play Now when it appears, out of the transport bar.
    @FocusState private var upNextFocus: UpNextOverlayView.Focus?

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

    public var body: some View {
        if PlayerEnginePreference.current == .aether {
            AetherPlayerView(request: request)
        } else {
            nativePlayerBody
        }
    }

    private var nativePlayerBody: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if let controller {
                LunePlayerViewController(
                    controller: controller,
                    itemDetail: itemDetail,
                    selectedMaxBitrate: selectedMaxBitrate,
                    subtitleStyle: subtitleStyle,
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

                if controller.shouldShowUpNext,
                   !upNextDismissed,
                   let nextEpisode = controller.nextEpisode {
                    UpNextOverlayView(
                        nextEpisode: nextEpisode,
                        // A credits auto-skip countdown (5 s) replaces the slower Up Next one.
                        countdownSeconds: controller.skipState.endsPlayback
                            ? (controller.skipState.countdownRemaining ?? (autoplayNextEnabled ? upNextCountdown : nil))
                            : (autoplayNextEnabled ? upNextCountdown : nil),
                        focus: $upNextFocus,
                        onPlayNow: {
                            Task { await playNextEpisode(nextEpisode, with: controller) }
                        },
                        onCancel: {
                            upNextDismissed = true
                            controller.cancelAutoSkip()
                        }
                    )
                    .onAppear {
                        // Focus is in AVPlayerViewController; move it once the card is in place.
                        Task { @MainActor in upNextFocus = .playNow }
                    }
                    .task(id: "\(nextEpisode.id)-\(autoplayNextEnabled)") {
                        guard autoplayNextEnabled else { return }
                        upNextCountdown = 10
                        while upNextCountdown > 0 && !Task.isCancelled && !upNextDismissed {
                            try? await Task.sleep(for: .seconds(1))
                            if Task.isCancelled || upNextDismissed { return }
                            upNextCountdown -= 1
                        }
                        if !Task.isCancelled && !upNextDismissed {
                            // Not awaited here: loading the next episode clears
                            // `controller.nextEpisode`, which removes this card and cancels its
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
            controller?.stop()
        }
        .onChange(of: controller?.status) { _, newStatus in
            guard let newStatus, let controller else { return }
            if newStatus == .ended {
                if let next = controller.nextEpisode, autoplayNextEnabled, !upNextDismissed {
                    Task { await playNextEpisode(next, with: controller) }
                } else {
                    router.dismissPlayback()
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
                title: "Playback Error",
                message: message,
                canRetry: true,
                controller: controller
            )
        case .stoppedByAdmin:
            errorRecoveryCard(
                title: "Playback Stopped",
                message: "This stream was stopped by a server administrator.",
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
                            LunePrimaryButton("Retry", systemImage: "arrow.clockwise") {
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
                            }
                        }

                        LuneSecondaryGlassButton("Close", minHeight: 60) {
                            controller.stop()
                            router.dismissPlayback()
                        }
                    }
                }
                .padding(.top, 8)
            }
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

        activeItemID = request.itemID
        activeTitle = request.title
        selectedMaxBitrate = session.currentUser?.preferences.maxBitrate
        upNextDismissed = false

        let parsedSubIndex = request.subtitleID.flatMap(Int.init)

        async let detailFetch: MediaItemDetailDTO? = try? await session.client.itemDetail(id: request.itemID)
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
        if let loaded = await detailFetch {
            itemDetail = loaded
            if activeTitle == nil {
                activeTitle = loaded.title
            }
        }
    }

    private func playNextEpisode(_ next: MediaItemSummaryDTO, with controller: PlaybackController) async {
        upNextDismissed = false
        upNextCountdown = 10
        activeItemID = next.id
        activeTitle = next.title
        itemDetail = nil

        async let detailFetch: MediaItemDetailDTO? = try? await session.client.itemDetail(id: next.id)
        await controller.load(
            itemID: next.id,
            startPositionMS: 0,
            maxBitrate: selectedMaxBitrate
        )
        if let loaded = await detailFetch {
            itemDetail = loaded
        }
    }
}
