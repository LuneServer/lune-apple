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
    @State private var upNextDismissed = false
    @State private var upNextCountdown: Int = 10

    public init(request: PlaybackLaunchRequest) {
        self.request = request
        self._activeItemID = State(initialValue: request.itemID)
        self._activeTitle = State(initialValue: request.title)
    }

    private var autoplayNextEnabled: Bool {
        session.currentUser?.preferences.autoplayNext ?? true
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
                    }
                )
                .ignoresSafeArea()

                if controller.shouldShowUpNext,
                   !upNextDismissed,
                   let nextEpisode = controller.nextEpisode {
                    UpNextOverlayView(
                        nextEpisode: nextEpisode,
                        countdownSeconds: autoplayNextEnabled ? upNextCountdown : nil,
                        onPlayNow: {
                            Task { await playNextEpisode(nextEpisode, with: controller) }
                        },
                        onCancel: {
                            upNextDismissed = true
                        }
                    )
                    .task(id: "\(nextEpisode.id)-\(autoplayNextEnabled)") {
                        guard autoplayNextEnabled else { return }
                        upNextCountdown = 10
                        while upNextCountdown > 0 && !Task.isCancelled && !upNextDismissed {
                            try? await Task.sleep(for: .seconds(1))
                            if Task.isCancelled || upNextDismissed { return }
                            upNextCountdown -= 1
                        }
                        if !Task.isCancelled && !upNextDismissed {
                            await playNextEpisode(nextEpisode, with: controller)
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
