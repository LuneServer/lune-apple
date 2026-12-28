import AetherEngine
import SwiftUI
import UIKit
import LuneKit
import LuneUI

/// Full-viewport Apple TV playback experience powered by `AetherEngine`:
/// true MKV Direct Play, hardware VideoToolbox / dav1d decode, HDR10 / Dolby Vision
/// display switching, E-AC-3 Atmos passthrough, styled ASS (`libass`) & PGS subtitles,
/// and a calm Liquid Glass tvOS 26 HUD.
struct AetherPlayerView: View {
    let request: PlaybackLaunchRequest

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(WatchTogetherCoordinator.self) private var together
    @Environment(\.luneArtworkFetcher) private var artworkFetcher
    @Environment(\.luneArtworkProvider) private var artworkProvider
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    @State private var engine: AetherEngine?
    @State private var initError: String?

    @State private var activeItemID: String
    @State private var activeTitle: String?
    @State private var itemDetail: MediaItemDetailDTO?
    @State private var plan: PlaybackPlan?
    @State private var selectedMaxBitrate: Int64?
    /// A style picked in the player's Subtitles menu, shown at once while it saves.
    @State private var pickedSubtitleStyle: SubtitleStyle?

    // Engine state mirrored via Combine `.onReceive`
    @State private var playerState: PlaybackState = .idle
    /// The last settled play/pause state. A seek passes through `.seeking` (and buffering through
    /// `.loading`), so scrub-vs-skip decisions use this instead of `playerState`: a second skip
    /// click while playing must not land mid-seek and open the paused preview for a split second.
    @State private var isUserPaused = false
    @State private var isBuffering = false
    /// The engine accepted `load()` and declared play intent, but transport hasn't rolled yet.
    @State private var isEngineStarting = false
    /// Non-zero only for pre-seeked EVENT/unknown-duration HLS streams whose local 0:00 sits at
    /// this offset into the title.
    @State private var streamOffsetSeconds: Double = 0
    @State private var clock = PlayerClock()
    /// The playhead is in the closing credits, where Up Next shows.
    @State private var isInCredits = false
    @State private var duration: Double = 0
    @State private var videoFormat: VideoFormat = .sdr
    @State private var audioTracks: [TrackInfo] = []
    @State private var subtitleTracks: [TrackInfo] = []
    @State private var activeAudioTrackIndex: Int?
    @State private var activeSubtitleTrackIndex: Int?
    @State private var subtitleCues: [SubtitleCue] = []

    // HUD, chapters & Up Next
    @State private var isHUDVisible = true
    @State private var showInfoPanel = false
    @State private var selectedInfoTab: PlayerInfoTab = .info
    @State private var pendingSeekTarget: Double?
    /// Paused scrub preview: the time being previewed while the video holds its current frame.
    /// Select commits (seek + play), Menu cancels and stays put. `nil` when not scrubbing.
    @State private var scrubTarget: Double?
    @State private var isRemotePanning = false
    @State private var panIsScrubbing = false
    @State private var lastPanAt: Date = .distantPast
    @State private var lastArrowPressAt: Date = .distantPast
    @State private var trickplay = TrickplayPreviewStore()
    @State private var seekTask: Task<Void, Never>?
    @State private var hudHideTask: Task<Void, Never>?
    @State private var progressSyncTask: Task<Void, Never>?
    @State private var lastSyncedPositionMS: Int64 = -1
    @State private var nextEpisode: MediaItemSummaryDTO?
    @State private var upNextDismissed = false
    /// Seconds left on the Up Next countdown, nil when it isn't running.
    @State private var upNextCountdown: Int?
    /// The file played to the end and Up Next is counting down over its last frame.
    @State private var playbackEnded = false
    @State private var stoppedByAdmin = false
    @State private var loads = PlayerLoads()
    /// The last moment really watched, for a stream that breaks off.
    @State private var watched = WatchedPosition()
    /// What a `streamFailure` probe is checking: only `.ended` counts as watched if closed mid-probe.
    @State private var failureProbe: StreamFailureProbe = .none
    /// In-flight item detail fetch for the active load, awaited before saving a failure's watched mark.
    @State private var detailTask: Task<MediaItemDetailDTO?, Never>?
    /// Checks whether a resumed load stalled before playing a single frame because the file is cut off.
    @State private var startupCheckTask: Task<Void, Never>?
    /// The stream broke off and the server has proven why.
    @State private var endFailure: StreamFailure?
    /// The film ran to its end, wherever its file says that is.
    @State private var didFinish = false
    @State private var skipTracker = SkipSegmentTracker()
    @State private var skipState: SkipState = .none

    // Pause synopsis: paused with the controls idle, they give way to the title and synopsis.
    @State private var showPauseSynopsis = false
    /// Bumped on every remote interaction, so the idle countdown starts over.
    @State private var pauseIdleGeneration = 0
    /// Input arriving just after a press dismissed the synopsis belongs to that press (a swipe
    /// delivers a pan and then a move), so it is swallowed rather than acted on.
    @State private var pauseSynopsisDismissedAt: Date = .distantPast

    // Watch Together: while in a room, the room (not this player) decides when to play and where.
    @State private var togetherSync = AetherTogetherSync()
    @State private var showTogetherPanel = false
    /// Room-closed reason held across an end-of-stream check so `closePlayer()` still explains why.
    @State private var pendingExitTogetherNotice: String?

    private var isInTogetherLobby: Bool {
        together.activeSession?.room.state == .lobby
    }

    /// The film has ended in a room with nothing lined up: everyone stays together on the end
    /// screen instead of being dropped out one by one.
    private var isAtTogetherEnd: Bool { together.activeSession != nil && isAtEnd }

    private var isCheckingEnd: Bool { failureProbe == .ended }

    /// The film is over and nothing follows it.
    private var isAtEnd: Bool {
        playerState == .ended
            && !isUpNextVisible
            && !isCheckingEnd
            // Up Next is about to count down; it appears once the film is saved as watched.
            && !(nextEpisode != nil && autoplayNextEnabled && !upNextDismissed)
            && !hasBlockingPlaybackError
    }

    private var hasBlockingPlaybackError: Bool {
        if stoppedByAdmin || initError != nil || endFailure != nil { return true }
        if case .error = playerState { return true }
        return false
    }

    /// Nothing here is left to steer: the film has ended, or a card says why it stopped. The remote
    /// then belongs to the buttons on screen, never to the film or the room.
    private var isPictureOver: Bool { hasBlockingPlaybackError || playerState == .ended }

    private enum HUDFocusTarget: Hashable {
        case surface
        case timeline
        case skipChapter
        case infoTab(PlayerInfoTab)
    }

    /// Swipe-down panel tabs mirroring `AVPlayerViewController.customInfoViewControllers`.
    enum PlayerInfoTab: String, Hashable, Identifiable {
        case info
        case chapters
        case mediaInfo

        var id: String { rawValue }

        var title: String {
            switch self {
            case .info: return "Info"
            case .chapters: return "Chapters"
            case .mediaInfo: return "Media info"
            }
        }
    }

    @FocusState private var hudFocus: HUDFocusTarget?
    /// Focus on the Up Next card's buttons, kept apart from `hudFocus` because the card is a
    /// shared view. `restoreFocus()` hands it `.playNow` whenever the card shows with the HUD hidden.
    @FocusState private var upNextFocus: UpNextOverlayView.Focus?
    @FocusState private var cardFocus: CardFocus?

    private enum CardFocus: Hashable {
        case retry
        case close
    }

    init(request: PlaybackLaunchRequest) {
        self.request = request
        self._activeItemID = State(initialValue: request.itemID)
        self._activeTitle = State(initialValue: request.title)
    }

    private var autoplayNextEnabled: Bool {
        session.currentUser?.preferences.autoplayNext ?? true
    }

    private var effectiveDuration: Double {
        // On a pre-seeked EVENT playlist `engine.$duration` is only the growing remuxed span,
        // not the full title's length.
        if streamOffsetSeconds > 0, let ms = plan?.durationMS, ms > 0 {
            return Double(ms) / 1000.0
        }
        if duration.isFinite && duration > 0 { return duration }
        if let ms = plan?.durationMS, ms > 0 { return Double(ms) / 1000.0 }
        return 0
    }

    private var resolvedChapters: [LuneKit.ChapterInfo] {
        if let planChapters = plan?.chapters, !planChapters.isEmpty {
            return planChapters
        }
        return itemDetail?.chapters ?? []
    }

    /// Skip segments from the plan (chapters + TheIntroDB / IntroDB), else the item's skippable chapters.
    private var resolvedSegments: [SkipSegment] {
        if let segments = plan?.segments, !segments.isEmpty { return segments }
        return SkipSegment.fromChapters(resolvedChapters)
    }

    private var skipTrackerKey: String {
        "\(activeItemID)|" + resolvedSegments.map(\.id).joined(separator: ",")
    }

    private var subtitleStyle: SubtitleStyle {
        pickedSubtitleStyle ?? session.currentUser?.preferences.effectiveSubtitleStyle ?? .default
    }

    private func selectSubtitleStyle(_ style: SubtitleStyle) {
        pickedSubtitleStyle = style
        scheduleHUDAutoHide()
        Task { await session.saveSubtitleStyle(style) }
    }

    private var autoSkipPolicy: AutoSkipPolicy {
        AutoSkipPolicy(
            preferences: session.currentUser?.preferences,
            isEpisode: itemDetail?.kind == "episode" || nextEpisode != nil,
            canAdvanceToNext: nextEpisode != nil && autoplayNextEnabled && !upNextDismissed
        )
    }

    /// The segment the Skip pill offers. The Up Next screen replaces it while it shows.
    private var activeSkipSegment: SkipSegment? {
        if isUpNextVisible { return nil }
        return skipState.segment
    }

    private var skipPillLabel: String {
        guard let segment = skipState.segment else { return "Skip" }
        return skipState.countdownRemaining.map { segment.countdownLabel($0) } ?? segment.skipLabel
    }

    /// The Up Next screen's phase (closing credits, or the end of the file), nil while the
    /// episode plays full screen. Only with a next episode and Autoplay Next Episode on.
    private var upNextPhase: UpNextPhase? {
        guard nextEpisode != nil, autoplayNextEnabled, !upNextDismissed, !hasBlockingPlaybackError else { return nil }
        if playbackEnded { return .ended }
        return isInCredits ? .credits : nil
    }

    /// What follows the clock, kept out of `body` so that only this runs as it moves.
    private var clockWatchers: some View {
        let durationMS = Int64(effectiveDuration * 1000.0)
        let segments = resolvedSegments
        return ZStack {
            PlayerClockWatcher(clock: clock, value: \.time) { time in
                if loads.hasLoaded(activeItemID), playerState == .playing {
                    watched.note(time)
                    if watched.playedSeconds > 0, startupCheckTask != nil {
                        startupCheckTask?.cancel()
                        startupCheckTask = nil
                    }
                }
                updateSkipState()
            }
            PlayerClockWatcher(clock: clock, initial: true) { clock in
                UpNextTiming.phase(
                    positionMS: Int64(max(0, clock.time) * 1000.0),
                    durationMS: durationMS,
                    segments: segments,
                    hasEnded: false
                ) == .credits
            } onChange: { isInCredits = $0 }
        }
    }

    /// The Up Next screen is on screen.
    private var isUpNextVisible: Bool {
        upNextPhase != nil
    }

    /// A credits auto-skip countdown (5 s) replaces the slower Up Next one.
    private var upNextDisplayedCountdown: (seconds: Int?, total: Int) {
        if skipState.endsPlayback, let remaining = skipState.countdownRemaining {
            return (remaining, SkipSegmentTracker.countdownSeconds)
        }
        return (upNextCountdown, upNextPhase?.countdownSeconds ?? UpNextTiming.creditsCountdownSeconds)
    }

    /// Natural content height of each swipe-down panel tab.
    private func infoTabHeight(_ tab: PlayerInfoTab) -> CGFloat {
        switch tab {
        case .info: return 330
        case .chapters:
            return resolvedChapters.contains { $0.thumbnailURL?.isEmpty == false }
                ? PlayerChaptersTabView.thumbnailTabHeight
                : PlayerChaptersTabView.textTabHeight
        case .mediaInfo: return 290
        }
    }

    /// Every tab uses the tallest available tab's height, so the panel doesn't resize as
    /// focus moves between Info, Chapters and Media Info.
    private var infoPanelContentHeight: CGFloat {
        availableInfoTabs.map(infoTabHeight).max() ?? 0
    }

    private var availableInfoTabs: [PlayerInfoTab] {
        var tabs: [PlayerInfoTab] = []
        if itemDetail != nil { tabs.append(.info) }
        if !resolvedChapters.isEmpty { tabs.append(.chapters) }
        if itemDetail != nil { tabs.append(.mediaInfo) }
        return tabs
    }

    /// For handlers and tasks. `body` must not read it: see `PlayerClock`.
    private var currentTime: Double { clock.time }

    /// Playhead shown in the HUD: the in-flight skip target while a seek is pending,
    /// so rapid left/right presses accumulate and the timecode responds instantly.
    private var displayTime: Double {
        scrubTarget ?? pendingSeekTarget ?? currentTime
    }

    private var isScrubbing: Bool { scrubTarget != nil }

    private var isHUDShown: Bool { isHUDVisible && !isPictureOver }

    // MARK: Pause synopsis

    private var pauseSynopsis: PlayerPauseSynopsis? {
        PlayerPauseSynopsis(
            detail: itemDetail,
            fallbackTitle: activeTitle,
            positionSeconds: currentTime,
            durationSeconds: effectiveDuration
        )
    }

    /// Settled on a paused frame with nothing else on screen that wants the remote. The synopsis
    /// may show (or keep showing) only while this holds.
    private var isPauseSynopsisAllowed: Bool {
        isUserPaused
            && playerState == .paused
            && !isBuffering
            && !isScrubbing
            && pendingSeekTarget == nil
            && !showInfoPanel
            && !showTogetherPanel
            && !isInTogetherLobby
            && !isUpNextVisible
            // A Skip pill takes focus when the HUD hides; leave it the moment.
            && activeSkipSegment == nil
            && !hasBlockingPlaybackError
            // VoiceOver users keep their controls.
            && !voiceOverEnabled
            && pauseSynopsis != nil
    }

    /// The idle countdown runs while the HUD rests on the scrubber (not in a track menu or on a
    /// button), and starts over whenever the viewer does anything.
    private var pauseSynopsisIdleKey: PlayerPauseSynopsis.IdleKey {
        PlayerPauseSynopsis.IdleKey(
            isArmed: isPauseSynopsisAllowed && isHUDVisible && hudFocus == .timeline && !showPauseSynopsis,
            generation: pauseIdleGeneration
        )
    }

    private var isPauseSynopsisVisible: Bool {
        showPauseSynopsis && isPauseSynopsisAllowed && !isHUDVisible
    }

    /// Content badges for the focused scrubber: resolution, dynamic range and audio format.
    private var formatPills: [String] {
        var pills: [String] = []
        if let resolution = DetailFormatting.resolutionLabel(width: itemDetail?.videoWidth, height: itemDetail?.videoHeight) {
            pills.append(resolution)
        }
        if videoFormat != .sdr {
            pills.append(AetherTrackLabels.videoFormatLabel(videoFormat))
        }
        if let track = audioTracks.first(where: { $0.id == activeAudioTrackIndex }) {
            if track.isAtmos {
                pills.append("Dolby Atmos")
            } else if track.channels > 2, let ch = DetailFormatting.audioChannelsLabel(track.channels) {
                pills.append(ch)
            }
        }
        if let subIdx = activeSubtitleTrackIndex,
           let sub = subtitleTracks.first(where: { $0.id == subIdx }),
           sub.isHearingImpaired {
            pills.append("SDH")
        } else if activeSubtitleTrackIndex != nil {
            pills.append("CC")
        }
        return pills
    }

    private var videoSize: CGSize? {
        if let w = itemDetail?.videoWidth, let h = itemDetail?.videoHeight, w > 0, h > 0 {
            return CGSize(width: CGFloat(w), height: CGFloat(h))
        }
        return nil
    }

    var body: some View {
        ZStack {
            LuneColor.canvas.ignoresSafeArea()

            if let engine {
                if isUpNextVisible, let nextEpisode {
                    UpNextBackdrop(nextEpisode: nextEpisode)
                }

                AetherPlayerSurface(engine: engine)
                    .upNextPicture(isActive: isUpNextVisible, videoSize: videoSize)
                    .ignoresSafeArea()
                    .background(bindEngineObservers(engine))

                // Siri Remote catcher. `AetherPlayerSurface` is not focusable, and SwiftUI only
                // delivers `.onMoveCommand` / `.onPlayPauseCommand` while a descendant holds focus.
                // Without this layer the hidden-HUD state has nothing focused, so every press
                // except Menu (handled by the full-screen cover) is dropped.
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    // While a card holds focus the catcher stays out of the way, so up/down can't
                    // drop focus onto an invisible full-screen target.
                    .focusable(
                        !isHUDShown && !isUpNextVisible && !isAtTogetherEnd && !hasBlockingPlaybackError,
                        interactions: .activate
                    )
                    .focused($hudFocus, equals: .surface)
                    .focusEffectDisabled()
                    .onTapGesture { remote(.select) }

                // Raw touch-surface pans and arrow clicks, which `.onMoveCommand` can't tell apart.
                RemoteInputObserver(
                    onPan: { remote(.pan($0)) },
                    onArrowPress: { _ in lastArrowPressAt = .now }
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

                if !isUpNextVisible {
                    PlayerClockReader(clock: clock) { clock in
                        AetherSubtitleOverlayView(
                            cues: subtitleCues,
                            sourceTime: clock.sourceTime,
                            videoSize: videoSize,
                            style: subtitleStyle
                        )
                    }
                }

                // Floating Skip Intro / Recap / Credits Liquid Glass pill. During an auto-skip
                // countdown it reads "Skipping Intro in 3"; select skips now, Menu keeps watching.
                if let segment = activeSkipSegment, !isHUDVisible, !isPictureOver {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            VStack(alignment: .trailing, spacing: 14) {
                                LunePrimaryButton(skipPillLabel, systemImage: "forward.end.fill") {
                                    performSkip(segment)
                                }
                                .focused($hudFocus, equals: .skipChapter)
                                .luneTabular()

                                if skipState.countdownRemaining != nil {
                                    Text("Press Menu to keep watching")
                                        .font(.system(size: 22, weight: .medium))
                                        .foregroundStyle(LuneColor.accent.opacity(0.75))
                                        .shadow(color: LuneColor.scrimInk.opacity(0.6), radius: 6)
                                        .transition(.opacity)
                                }
                            }
                            .padding(.trailing, 80)
                            .padding(.bottom, 80)
                        }
                    }
                    .transition(.opacity)
                }

                // Liquid Glass Transport HUD
                if isHUDShown && !isInTogetherLobby {
                    hudOverlay(engine: engine)
                        .transition(.opacity)
                }

                // Paused with the HUD idle: title, meta line and synopsis over a Scrim Ink fade.
                if isPauseSynopsisVisible, let pauseSynopsis {
                    PlayerPauseSynopsisView(synopsis: pauseSynopsis)
                        .transition(.opacity)
                }

                // Watch Together status: who we're waiting for, synchronized starts, others' actions.
                if let status = togetherStatus {
                    WatchTogetherStatusPill(text: status.text, showsSpinner: status.spinner)
                        .frame(maxWidth: 1100)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 56)
                        .transition(.opacity)
                        .animation(.easeOut(duration: 0.2), value: status.text)
                }

                // Up Next: the next episode's details while this one plays on in the corner card.
                if let phase = upNextPhase, let nextEpisode {
                    UpNextOverlayView(
                        nextEpisode: nextEpisode,
                        phase: phase,
                        countdownSeconds: upNextDisplayedCountdown.seconds,
                        countdownTotal: upNextDisplayedCountdown.total,
                        focus: $upNextFocus,
                        onPlayNow: {
                            Task { await playNextEpisode(nextEpisode, automatic: false) }
                        },
                        onDismiss: {
                            dismissUpNext(phase)
                        }
                    )
                    .task(id: "\(nextEpisode.id)-\(phase)") {
                        upNextCountdown = UpNextTiming.startingCountdown(for: phase, current: upNextCountdown)
                        while let remaining = upNextCountdown, remaining > 0 {
                            try? await Task.sleep(for: .seconds(1))
                            if Task.isCancelled || upNextDismissed { return }
                            upNextCountdown = remaining - 1
                        }
                        if !Task.isCancelled && !upNextDismissed {
                            // Not awaited here: `playNextEpisode` clears `nextEpisode`, which
                            // removes this screen and cancels its task, and a cancelled task
                            // aborts the next episode's playback request ("cancelled").
                            Task { await playNextEpisode(nextEpisode, automatic: true) }
                        }
                    }
                }

                statusOverlay(engine: engine)
            } else if let initError {
                errorRecoveryCard(
                    title: "Player initialization error",
                    message: initError,
                    canRetry: false
                )
            } else if !isInTogetherLobby {
                loadingGlassHUD(message: activeTitle ?? "Preparing playback…")
            }

            // Persistent cinema-dark scrim while the lobby (or its Invite panel) is active, so
            // switching between the lobby card and the right-hand panel never slides or flashes it.
            if isInTogetherLobby || isAtTogetherEnd, !hasBlockingPlaybackError {
                LuneColor.scrimInk.opacity(0.60)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            // The lobby shows at once and says that the video is still loading: people can already be
            // invited, and an empty screen would look stuck.
            if let membership = together.activeSession,
               membership.room.state == .lobby,
               !showTogetherPanel,
               !hasBlockingPlaybackError {
                WatchTogetherLobbyView(
                    session: membership,
                    title: activeTitle ?? itemDetail?.title ?? "Watch Together",
                    onInvite: {
                        withAnimation(.easeOut(duration: 0.25)) {
                            showInfoPanel = false
                            showTogetherPanel = true
                        }
                    },
                    onLeave: {
                        leaveTogether()
                        closePlayer()
                    }
                )
                .transition(.opacity)
            }

            if isAtTogetherEnd, !showTogetherPanel, let membership = together.activeSession {
                WatchTogetherEndView(
                    session: membership,
                    nextEpisodeLabel: nextEpisode.map { next in
                        DetailFormatting.episodeCode(
                            season: next.seasonNumber,
                            episode: next.episodeNumber,
                            absolute: next.absoluteEpisodeNumber
                        ).map { "Play \($0)" } ?? "Play next"
                    },
                    onPlayNext: {
                        guard let nextEpisode else { return }
                        Task { await playNextEpisode(nextEpisode) }
                    },
                    onLeave: {
                        leaveTogether()
                        closePlayer()
                    }
                )
                .transition(.opacity)
            }

            if let membership = together.activeSession,
               showTogetherPanel,
               (isInTogetherLobby || (isHUDVisible && !isUpNextVisible)) {
                WatchTogetherPanel(
                    session: membership,
                    onClose: {
                        withAnimation(.easeOut(duration: 0.25)) {
                            showTogetherPanel = false
                        }
                    },
                    onLeave: {
                        let wasLobby = membership.room.state == .lobby
                        leaveTogether()
                        if wasLobby {
                            closePlayer()
                        }
                    }
                )
                .equatable()
                .frame(maxHeight: isInTogetherLobby ? 980 : 760, alignment: .top)
                .padding(.top, 48)
                .padding(.trailing, 48)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .ignoresSafeArea()
                // Fades in place: a sliding glass card re-samples the video under it every frame.
                .transition(.opacity)
            }
        }
        .background(clockWatchers)
        .preferredColorScheme(.dark)
        .defaultFocus($hudFocus, .timeline)
        .onChange(of: isHUDVisible) { _, _ in
            // Hand focus over explicitly once the HUD has been inserted/removed,
            // so remote presses always have a focused target to land on.
            restoreFocus()
        }
        .onChange(of: showInfoPanel) { _, isOpen in
            guard isOpen else {
                restoreFocus()
                return
            }
            // The swipe that opened the panel is still being resolved by the focus engine and
            // may land on the nearest (middle) tab, which also rewrites `selectedInfoTab`.
            // Pin the first tab now and again on the next run loop.
            let entryTab = availableInfoTabs.first ?? .info
            selectedInfoTab = entryTab
            hudFocus = .infoTab(entryTab)
            Task { @MainActor in
                selectedInfoTab = entryTab
                hudFocus = .infoTab(entryTab)
            }
        }
        .onChange(of: isPictureOver) { _, isOver in
            // A swipe or a preview still under way ends here with the picture.
            isRemotePanning = false
            panIsScrubbing = false
            if isOver { scrubTarget = nil }
            restoreFocus()
            // What takes focus next only appears in this same update, so ask again after it.
            Task { @MainActor in restoreFocus() }
        }
        .onChange(of: activeSkipSegment?.id) { _, _ in
            if !isHUDVisible { restoreFocus() }
        }
        .onChange(of: isUpNextVisible) { _, isVisible in
            if isVisible {
                // The HUD, panel and scrub preview don't show over Up Next (as on lune-web).
                hudHideTask?.cancel()
                scrubTarget = nil
                showInfoPanel = false
                withAnimation(.easeOut(duration: 0.2)) { isHUDVisible = false }
            } else {
                upNextCountdown = nil
            }
            guard !isHUDVisible else { return }
            restoreFocus()
            // The card (or, once it goes, the remote catcher) only becomes focusable in this
            // same update, so ask again once the hierarchy has caught up.
            Task { @MainActor in
                if !isHUDVisible { restoreFocus() }
            }
        }
        .onChange(of: skipTrackerKey, initial: true) { _, _ in
            skipTracker.reset(segments: resolvedSegments)
            updateSkipState()
        }
        .onChange(of: hudFocus) { _, newFocus in
            switch newFocus {
            case .infoTab(let tab):
                selectedInfoTab = tab
            case .timeline where showInfoPanel:
                // Swiping up out of the panel back onto the scrubber closes it, like AVKit.
                withAnimation(.easeOut(duration: 0.25)) { showInfoPanel = false }
                scheduleHUDAutoHide()
            default:
                break
            }
        }
        .task(id: pauseSynopsisIdleKey) {
            await runPauseSynopsisIdle()
        }
        .onChange(of: isPauseSynopsisAllowed) { _, allowed in
            // Playback resumed (the room, a seek) or something else took the screen: drop the
            // synopsis, and bring the controls back if the frame is still paused.
            guard !allowed, showPauseSynopsis else { return }
            showPauseSynopsis = false
            if playerState == .paused && !isUpNextVisible && !isInTogetherLobby {
                withAnimation(LuneMotion.ui) { isHUDVisible = true }
            }
        }
        .onPlayPauseCommand { remote(.playPause) }
        .onMoveCommand { remote(.move($0)) }
        .onExitCommand { remote(.menu) }
        .task(id: request.id) {
            await startInitialPlayback()
        }
        .onDisappear {
            teardownAndStop(resetDisplayCriteria: true)
            // Leaving the player leaves the Watch Together room.
            togetherSync.bind(nil)
            Task { await together.leave() }
        }
        .onChange(of: plan?.trickplay) { _, info in
            trickplay.configure(info, fetcher: artworkFetcher)
        }
        .onChange(of: scrubTarget) { _, target in
            if let target { trickplay.prepare(aroundSeconds: target) }
        }
        .onChange(of: playerState) { _, newState in
            if newState == .playing {
                didFinish = false
                scrubTarget = nil
                scheduleHUDAutoHide()
            } else if newState == .paused {
                hudHideTask?.cancel()
                withAnimation(.easeOut(duration: 0.2)) { isHUDVisible = true }
            }
        }
        // Watch Together: follow the app's membership, the room's updates and its closing.
        .onChange(of: together.activeSession?.roomID, initial: true) { _, roomID in
            if roomID == nil, together.session?.closedReason != nil {
                consumeClosedTogetherSession()
                return
            }
            togetherSync.bind(together.activeSession)
            // The end screen went with the room, and there is no film to go back to.
            if roomID == nil, isAtEnd, !loads.isClosed { closePlayer() }
        }
        .onChange(of: hasBlockingPlaybackError, initial: true) { hadFailed, failed in
            togetherSync.notePlaybackFailed(failed)
            guard failed != hadFailed else { return }
            if failed {
                showTogetherPanel = false
                showInfoPanel = false
            }
            restoreFocus()
            Task { @MainActor in restoreFocus() }
        }
        .onChange(of: isAtTogetherEnd) { _, atEnd in
            // The end screen takes focus itself; hand it back when the room moves on.
            if !atEnd { restoreFocus() }
        }
        .onChange(of: together.activeSession?.room) { _, room in
            togetherSync.roomDidChange()
            if room?.state != .lobby && showTogetherPanel && !isHUDVisible {
                withAnimation(.easeOut(duration: 0.2)) { showTogetherPanel = false }
            }
        }
        .onChange(of: together.session?.closedReason) { _, reason in
            guard reason != nil else { return }
            consumeClosedTogetherSession()
        }
        .onChange(of: activeItemID, initial: true) { _, itemID in
            togetherSync.noteItemLoading(itemID)
        }
        .onChange(of: plan != nil, initial: true) { _, hasPlan in
            togetherSync.hasPlan = hasPlan
        }
        .onChange(of: showTogetherPanel) { _, isOpen in
            if isOpen {
                hudHideTask?.cancel()
            } else {
                restoreFocus()
                scheduleHUDAutoHide()
            }
        }
    }

    /// Text for the Watch Together status pill, nil when there's nothing to say.
    private var togetherStatus: (text: String, spinner: Bool)? {
        if let membership = together.activeSession {
            let room = membership.room
            if !membership.canWatch {
                return ("The room is playing something your profile can’t watch", false)
            }
            if room.itemID != activeItemID {
                return ("Switching to what the room is watching…", true)
            }
            if room.state == .waiting {
                let names = room.waitingOn.filter { $0.id != membership.memberID }.map(\.displayName)
                return (names.isEmpty
                        ? "Getting everyone ready…"
                        : "Waiting for \(WatchTogetherCoordinator.formatNames(names))…", true)
            }
            if let seconds = togetherSync.countdownSeconds {
                return ("Starting together in \(max(1, seconds))…", true)
            }
        }
        if let notice = togetherSync.notice {
            return (notice, false)
        }
        if let inviteNotice = together.inPlayerInviteNotice {
            return (inviteNotice, false)
        }
        return nil
    }

    // MARK: - Combine Subscriptions (attached inside hud-wrapping helper via background)

    private func bindEngineObservers(_ engine: AetherEngine) -> some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onReceive(engine.$state) { state in
                let previous = playerState
                if case .error(let message) = state, let currentPlan = plan, currentPlan.itemID == activeItemID,
                   endFailure == nil, !stoppedByAdmin {
                    togetherSync.noteEngineState(state)
                    if !failureProbe.isActive {
                        let token = loads.current
                        let itemID = activeItemID
                        Task { await handlePlaybackError(message, plan: currentPlan, token: token, itemID: itemID) }
                    }
                    return
                }
                playerState = state
                togetherSync.noteEngineState(state)
                if state == .ended, previous != .ended, loads.hasLoaded(activeItemID) {
                    Task { await handleEnded() }
                }
                switch state {
                case .playing: isUserPaused = false
                case .paused: isUserPaused = true
                default: break
                }
            }
            .onReceive(engine.$playbackPhase) { phase in
                isEngineStarting = phase == .loading
            }
            .onReceive(engine.$isBuffering) { buffering in
                isBuffering = buffering
                togetherSync.noteBuffering(buffering)
            }
            .onReceive(engine.$isSeeking) { togetherSync.noteSeeking($0) }
            .onReceive(engine.clock.$currentTime) { time in
                let absolute = streamOffsetSeconds + time
                clock.setTime(absolute)
                togetherSync.noteClock(absolute)
            }
            .onReceive(engine.clock.$sourceTime) { clock.setSourceTime(streamOffsetSeconds + $0) }
            .onReceive(engine.clock.$bufferedPosition) { clock.setBufferedTime(streamOffsetSeconds + $0) }
            .onReceive(engine.$duration) { duration = $0 }
            .onReceive(engine.$videoFormat) { videoFormat = $0 }
            .onReceive(engine.$audioTracks) { tracks in
                audioTracks = tracks
                AetherDolbyLPCMBridge.reconcile(
                    engine: engine,
                    plan: plan,
                    audioTracks: tracks,
                    activeTrackIndex: activeAudioTrackIndex
                )
            }
            .onReceive(engine.$subtitleTracks) { subtitleTracks = $0 }
            .onReceive(engine.$activeAudioTrackIndex) { idx in
                activeAudioTrackIndex = idx
                AetherDolbyLPCMBridge.reconcile(
                    engine: engine,
                    plan: plan,
                    audioTracks: audioTracks,
                    activeTrackIndex: idx
                )
            }
            .onReceive(engine.$activeSubtitleTrackIndex) { activeSubtitleTrackIndex = $0 }
            .onReceive(engine.$subtitleCues) { subtitleCues = $0 }
    }

    // MARK: - Liquid Glass Transport HUD (AVKit-style layout)

    private func hudOverlay(engine: AetherEngine) -> some View {
        ZStack {
            // Subtle cinema edge scrims so HUD text stays AAA-legible over bright frames
            VStack(spacing: 0) {
                PlayerScrim.fade(to: 0.6, from: .bottom, to: .top)
                    .frame(height: 180)

                Spacer()

                PlayerScrim.fade(to: showInfoPanel ? 0.92 : 0.84, from: .top, to: .bottom)
                    .frame(height: showInfoPanel ? 760 : 420)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 0) {
                Spacer()

                // Title (left) + transport actions (right), above the scrubber like AVKit
                HStack(alignment: .bottom, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(activeTitle ?? itemDetail?.title ?? "")
                            .font(LuneFont.overlayTitle)
                            .tracking(LuneFont.Tracking.overlayTitle)
                            .foregroundStyle(LuneColor.ink)
                            .lineLimit(1)

                        // Which series and episode, as a sentence-case meta line under the title
                        // (no uppercase kicker above it).
                        if let detail = itemDetail,
                           detail.kind == "episode",
                           let seriesTitle = detail.seriesTitle, !seriesTitle.isEmpty {
                            let code = DetailFormatting.episodeCode(
                                season: detail.seasonNumber,
                                episode: detail.episodeNumber,
                                absolute: detail.absoluteEpisodeNumber
                            )
                            Text([seriesTitle, code].compactMap { $0 }.joined(separator: " · "))
                                .font(LuneFont.meta)
                                .foregroundStyle(LuneColor.accent.opacity(0.8))
                                .luneTabular()
                                .lineLimit(1)
                        }

                        // AVKit-style content badges (4K, Dolby Vision, Atmos…), shown only
                        // while the scrubber is focused, like the native transport bar.
                        if hudFocus == .timeline && !isScrubbing && !formatPills.isEmpty {
                            GlassEffectContainer(spacing: 8) {
                                HStack(spacing: 8) {
                                    ForEach(formatPills, id: \.self) { label in
                                        PlayerFormatPill(label)
                                    }
                                }
                            }
                            .padding(.top, 6)
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.2), value: hudFocus == .timeline)

                    Spacer(minLength: 24)

                    // Skip is the primary in its moment (One White Pill): the primary button,
                    // white under focus, like the floating Skip pill and Up Next's Play next.
                    if let segment = activeSkipSegment {
                        LunePrimaryButton(skipPillLabel, systemImage: "forward.end.fill") {
                            performSkip(segment)
                        }
                        .luneTabular()
                    }

                    if let membership = together.activeSession {
                        PlayerTogetherButton(
                            memberCount: membership.room.members.count,
                            isLive: membership.room.state != .lobby,
                            isActive: showTogetherPanel
                        ) {
                            toggleTogetherPanel()
                        }
                    }

                    if !audioTracks.isEmpty {
                        AetherTrackMenuButton(
                            title: "Audio",
                            systemImage: "waveform",
                            items: audioMenuItems(engine: engine)
                        )
                        .frame(width: 60, height: 60)
                    }

                    if !subtitleTracks.isEmpty {
                        AetherTrackMenuButton(
                            title: "Subtitles",
                            systemImage: "captions.bubble",
                            items: subtitleMenuItems(engine: engine),
                            trailingMenu: subtitleStyleMenu(current: subtitleStyle, onSelect: selectSubtitleStyle),
                            trailingKey: subtitleStyle
                        )
                        .frame(width: 60, height: 60)
                    }

                    AetherTrackMenuButton(
                        title: "Quality",
                        systemImage: "slider.horizontal.3",
                        items: qualityMenuItems()
                    )
                    .frame(width: 60, height: 60)
                }
                .padding(.bottom, 18)
                // The scrub preview floats over this row, like AVKit's thumbnail.
                .opacity(isScrubbing ? 0 : 1)
                .animation(.easeOut(duration: 0.15), value: isScrubbing)

                // Focusable scrubber. Playing: left/right clicks skip ±10 s (repeatable).
                // Paused: swipes / clicks preview a new position, select commits, Menu cancels.
                // Select otherwise toggles play/pause; swipe down opens the info panel.
                PlayerClockReader(clock: clock) { _ in
                    timelineBar(isFocused: hudFocus == .timeline)
                }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .focusable(true, interactions: .activate)
                    .focused($hudFocus, equals: .timeline)
                    .focusEffectDisabled()
                    .onTapGesture {
                        if isScrubbing {
                            commitScrub()
                        } else {
                            togglePlayPause()
                        }
                    }

                if showInfoPanel && !availableInfoTabs.isEmpty {
                    infoPanel
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 80)
            .padding(.bottom, showInfoPanel ? 36 : 54)
        }
    }

    private func timelineBar(isFocused: Bool) -> some View {
        let total = max(1, effectiveDuration)
        let shownTime = displayTime
        let progress = min(max(shownTime / total, 0), 1)
        let buffered = min(max(clock.bufferedTime / total, 0), 1)
        let barHeight: CGFloat = isFocused ? 12 : 8

        return VStack(spacing: 10) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(isFocused ? 0.26 : 0.18))
                        .frame(height: barHeight)

                    Capsule()
                        .fill(Color.white.opacity(0.32))
                        .frame(width: geo.size.width * buffered, height: barHeight)

                    Capsule()
                        .fill(LuneColor.accent)
                        .frame(width: geo.size.width * progress, height: barHeight)

                    // Chapter ticks
                    ForEach(resolvedChapters) { chapter in
                        let frac = min(max((Double(chapter.startMS) / 1000.0) / total, 0), 1)
                        if frac > 0.01 && frac < 0.99 {
                            Rectangle()
                                .fill(Color.black.opacity(0.65))
                                .frame(width: 3, height: barHeight + 2)
                                .offset(x: geo.size.width * frac)
                        }
                    }

                    // While previewing, mark where Menu would return to.
                    if isScrubbing {
                        let origin = min(max(currentTime / total, 0), 1)
                        Capsule()
                            .fill(LuneColor.ink.opacity(0.75))
                            .frame(width: 4, height: barHeight + 10)
                            .offset(x: geo.size.width * origin - 2)
                    }

                    if isFocused {
                        Circle()
                            .fill(LuneColor.ink)
                            .frame(width: 22, height: 22)
                            .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                            .offset(x: geo.size.width * progress - 11)
                    }
                }
                .frame(height: geo.size.height)
                .overlay(alignment: .bottomLeading) {
                    if let scrubTarget {
                        let previewWidth = TrickplayScrubPreview.thumbWidth
                        let x = min(max(geo.size.width * progress - previewWidth / 2, 0), max(0, geo.size.width - previewWidth))
                        TrickplayScrubPreview(
                            tile: trickplay.tile(atSeconds: scrubTarget),
                            hasTrickplay: trickplay.info != nil,
                            aspectRatio: trickplay.aspectRatio,
                            targetTime: scrubTarget,
                            currentTime: currentTime
                        )
                        .frame(width: previewWidth)
                        .offset(x: x, y: -(geo.size.height + 18))
                        .transition(.opacity)
                    }
                }
            }
            .frame(height: 22)
            .animation(.easeOut(duration: 0.15), value: isScrubbing)
            .animation(.easeOut(duration: 0.15), value: isFocused)

            HStack(spacing: 12) {
                if playerState != .playing {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(LuneColor.ink)
                }

                Text(DetailFormatting.timecode(ms: Int64(max(0, shownTime) * 1000.0)))
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(LuneColor.ink)
                    .luneTabular()

                Spacer()

                let remaining = max(0, effectiveDuration - shownTime)
                Text("-\(DetailFormatting.timecode(ms: Int64(remaining * 1000.0)))")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(LuneColor.inkSecondary)
                    .luneTabular()
            }
        }
    }

    // MARK: - Swipe-Down Info Panel (AVKit customInfoViewControllers parity)

    private var infoPanel: some View {
        let tabs = availableInfoTabs
        let current = tabs.contains(selectedInfoTab) ? selectedInfoTab : (tabs.first ?? .info)

        return VStack(alignment: .leading, spacing: 8) {
            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 14) {
                    ForEach(tabs) { tab in
                        Button {
                            selectedInfoTab = tab
                        } label: {
                            Text(tab.title)
                                .font(LuneFont.cardTitle)
                                .foregroundStyle(tab == current ? LuneColor.ink : LuneColor.inkSecondary)
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.glass)
                        .focused($hudFocus, equals: .infoTab(tab))
                    }
                }
            }
            // Without a focus section the focus engine drops a swipe-down from the full-width
            // scrubber onto the geometrically nearest (middle) tab; this pins entry to Info.
            .focusSection()
            .defaultFocus($hudFocus, .infoTab(current))
            .padding(.top, 22)

            Group {
                switch current {
                case .info:
                    if let detail = itemDetail {
                        PlayerInfoTabView(item: detail, plan: plan)
                            .frame(height: infoTabHeight(.info))
                    }
                case .chapters:
                    PlayerChaptersTabView(chapters: resolvedChapters) { startMS in
                        userSeek(to: Double(startMS) / 1000.0)
                    }
                    .frame(height: infoTabHeight(.chapters))
                case .mediaInfo:
                    if let detail = itemDetail {
                        PlayerMediaInfoTabView(
                            item: detail,
                            plan: plan,
                            selectedAudioIndex: activeAudioTrackIndex,
                            selectedSubtitleIndex: activeSubtitleTrackIndex.flatMap { streamIdx in
                                plan?.subtitles.first(where: { $0.streamIndex == streamIdx })?.index
                            },
                            burnSubtitleStreamIndex: nil
                        )
                        .frame(height: infoTabHeight(.mediaInfo))
                    }
                }
            }
            .frame(height: infoPanelContentHeight, alignment: .top)
            // The shared tab views carry AVKit's 48pt inset; align them with the scrubber.
            .padding(.horizontal, -48)
        }
    }

    // MARK: - Status / Error Overlays

    @ViewBuilder
    private func statusOverlay(engine: AetherEngine) -> some View {
        if stoppedByAdmin {
            errorRecoveryCard(
                title: "Playback stopped",
                message: "The person who runs this server stopped it.",
                canRetry: false
            )
        } else if let endFailure {
            errorRecoveryCard(
                title: endFailure.heading,
                message: endFailure.message(isAdmin: session.currentUser?.isAdmin == true),
                canRetry: true
            )
        } else if case .error(let message) = playerState {
            errorRecoveryCard(
                title: "Couldn’t play this",
                message: message,
                canRetry: true
            )
        } else if (playerState == .loading || isBuffering || failureProbe.isActive || isEngineStarting) && !isInTogetherLobby {
            ProgressView()
                .controlSize(.large)
                .tint(LuneColor.ink)
                .allowsHitTesting(false)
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

    private func errorRecoveryCard(title: String, message: String, canRetry: Bool) -> some View {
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
                                retry()
                            }
                            .focused($cardFocus, equals: .retry)
                        }

                        LuneSecondaryGlassButton("Close", minHeight: 60) {
                            closePlayer()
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

    // MARK: - Menu Builders (UIKit-backed to avoid tvOS 26 SwiftUI Menu blink)

    private func audioMenuItems(engine: AetherEngine) -> [AetherMenuItem] {
        audioTracks.map { track in
            AetherMenuItem(
                id: "audio-\(track.id)",
                title: AetherTrackLabels.audioTitle(track),
                isSelected: activeAudioTrackIndex == track.id
            ) {
                engine.selectAudioTrack(index: track.id)
                loads.pickAudio(track.id)
                scheduleHUDAutoHide()
            }
        }
    }

    private func subtitleMenuItems(engine: AetherEngine) -> [AetherMenuItem] {
        var items: [AetherMenuItem] = [
            AetherMenuItem(
                id: "sub-off",
                title: "Off",
                isSelected: activeSubtitleTrackIndex == nil
            ) {
                engine.clearSubtitle()
                loads.pickSubtitle(.off)
                scheduleHUDAutoHide()
            }
        ]
        for track in subtitleTracks {
            items.append(
                AetherMenuItem(
                    id: "sub-\(track.id)",
                    title: AetherTrackLabels.subtitleTitle(track, plan: plan),
                    isSelected: activeSubtitleTrackIndex == track.id
                ) {
                    engine.selectSubtitleTrack(index: track.id)
                    loads.pickSubtitle(.engineTrack(track.id))
                    scheduleHUDAutoHide()
                }
            )
        }
        return items
    }

    private func qualityMenuItems() -> [AetherMenuItem] {
        let presets: [(title: String, bitrate: Int64?)] = [
            ("Auto", nil),
            ("4K · 20 Mbps", 20_000_000),
            ("1080p · 10 Mbps", 10_000_000),
            ("720p · 4 Mbps", 4_000_000),
        ]
        return presets.map { preset in
            AetherMenuItem(
                id: "q-\(preset.bitrate.map(String.init) ?? "auto")",
                title: preset.title,
                isSelected: selectedMaxBitrate == preset.bitrate
            ) {
                selectedMaxBitrate = preset.bitrate
                load(from: loads.reload(
                    activeItemID,
                    positionSeconds: currentTime,
                    audioStreamIndex: activeAudioTrackIndex,
                    subtitle: activeSubtitleTrackIndex.map(SubtitleStart.engineTrack) ?? .off
                ))
            }
        }
    }

    // MARK: - Remote Actions

    private enum RemoteInput {
        case select
        case playPause
        case menu
        case move(MoveCommandDirection)
        case pan(RemoteInputObserver.PanPhase)
    }

    /// Every press and swipe that no button takes comes through here, so that none of them can
    /// reach the film or the room while something else is on screen.
    private func remote(_ input: RemoteInput) {
        switch input {
        case .menu:
            handleExitCommand()
        case _ where isPictureOver:
            break
        case .playPause:
            handlePlayPause()
        case _ where isInTogetherLobby:
            // Only Play/Pause means anything in the lobby: it is this member's vote to start.
            break
        case .select:
            // Also the click that dismisses the pause synopsis: it only shows the HUD.
            showHUDTemporarily()
        case .move(let direction):
            handleRemoteMove(direction)
        case .pan(let phase):
            handleRemotePan(phase)
        }
    }

    private func handlePlayPause() {
        // Up Next has no transport controls; its buttons take select.
        if isUpNextVisible { return }
        // Play/Pause on the pause synopsis brings the controls back and resumes (through the
        // room when in one): it is a play button, not just a wake-up press.
        if consumeInputForPauseSynopsis() {
            togglePlayPause()
            return
        }
        if isScrubbing {
            commitScrub()
        } else {
            togglePlayPause()
        }
    }

    private func togglePlayPause() {
        guard let engine else { return }
        if togetherSync.isActive {
            togetherSync.requestPlayPause()
            showHUDTemporarily()
            return
        }
        if playerState == .playing {
            engine.pause()
            Task { await syncProgressNow() }
        } else {
            engine.play()
        }
        showHUDTemporarily()
    }

    /// `.onMoveCommand` fires for clicks on the clickpad ring and for swipes alike. Only a move
    /// that follows an arrow press is a click; the rest come from the touch surface, which
    /// `handleRemotePan` already handles, so they must not also skip.
    /// A recent arrow press always wins; with no press and no touch activity (an observer that
    /// isn't installed) the move is treated as a click too, so skips are never dropped.
    private var moveIsClick: Bool {
        if Date.now.timeIntervalSince(lastArrowPressAt) < 0.35 { return true }
        return !(isRemotePanning || Date.now.timeIntervalSince(lastPanAt) < 0.25)
    }

    private func handleRemoteMove(_ direction: MoveCommandDirection) {
        // The move that trails the swipe which just dismissed the synopsis.
        if isInPauseSynopsisSwipeTail { return }
        // On the pause synopsis a click or swipe only brings the controls back.
        if consumeInputForPauseSynopsis() { return }
        pauseIdleGeneration &+= 1
        // On the Up Next screen, left/right move between its buttons (the focus engine does
        // that) rather than skipping, and the HUD stays hidden.
        if isUpNextVisible || upNextFocus != nil {
            return
        }
        // The Watch Together panel's controls take the remote while it's open.
        if showTogetherPanel {
            return
        }

        let horizontal = direction == .left || direction == .right
        if horizontal && !moveIsClick {
            // A swipe: never jumps playback. It reveals the HUD; paused scrubbing is driven by the pan.
            if !isHUDVisible { showHUDTemporarily() } else { scheduleHUDAutoHide() }
            return
        }

        // Paused (or already previewing): clicks step the preview instead of seeking.
        if horizontal && (isScrubbing || (isUserPaused && hudFocus == .timeline)) {
            nudgeScrub(by: direction == .left ? -10 : 10)
            return
        }
        if isScrubbing && direction == .down {
            return
        }

        if !isHUDVisible {
            switch direction {
            case .left:
                skip(by: -10)
            case .right:
                skip(by: 10)
            case .down:
                if !availableInfoTabs.isEmpty { openInfoPanel(animated: false) }
            default:
                break
            }
            showHUDTemporarily()
            return
        }

        // With the scrubber focused, left/right keep skipping on every press (the focus engine
        // has nowhere to go sideways), and down opens the info panel beneath it.
        if hudFocus == .timeline {
            switch direction {
            case .left:
                skip(by: -10)
            case .right:
                skip(by: 10)
            case .down:
                if !availableInfoTabs.isEmpty {
                    openInfoPanel(animated: true)
                }
            default:
                break
            }
        }
        scheduleHUDAutoHide()
    }

    /// Relative skip that stacks rapid presses on top of the pending target instead of the
    /// (still-settling) engine clock, so repeated presses always advance.
    private func skip(by delta: Double) {
        guard togetherSync.mayControl() else { return }
        var target = max(0, (pendingSeekTarget ?? currentTime) + delta)
        if effectiveDuration > 0 {
            target = min(effectiveDuration, target)
        }
        pendingSeekTarget = target
        seekTask?.cancel()
        seekTask = Task {
            await seek(to: target)
            if pendingSeekTarget == target {
                pendingSeekTarget = nil
            }
        }
        // In a room the seek moves everyone: applied here at once, sent after a short pause so
        // rapid clicks coalesce.
        togetherSync.noteLocalSeek(to: target)
    }

    /// A one-off seek the viewer asked for (a chapter, a Skip pill). In a room it moves everyone.
    private func userSeek(to target: Double) {
        guard togetherSync.mayControl() else { return }
        Task { await seek(to: target) }
        togetherSync.noteLocalSeek(to: target, immediate: true)
    }

    // MARK: - Paused Scrub Preview

    /// Touch-surface pans. Paused with the scrubber focused, a horizontal pan moves the preview
    /// target; otherwise it only reveals the HUD (playing swipes never seek).
    private func handleRemotePan(_ phase: RemoteInputObserver.PanPhase) {
        lastPanAt = .now
        switch phase {
        case .began(let horizontal):
            isRemotePanning = true
            if consumeInputForPauseSynopsis(armsSwipeTail: true) {
                // This swipe dismissed the synopsis: it must not also scrub.
                panIsScrubbing = false
                return
            }
            pauseIdleGeneration &+= 1
            panIsScrubbing = horizontal
                && engine != nil
                && isUserPaused
                && playerState != .loading
                && isHUDVisible
                && !showInfoPanel
                && hudFocus == .timeline
                && effectiveDuration > 0
            if panIsScrubbing, scrubTarget == nil {
                scrubTarget = currentTime
            }
        case .changed(let deltaX, let velocityX):
            guard panIsScrubbing, let target = scrubTarget else { return }
            scrubTarget = clampedTime(target + Double(deltaX) * scrubSecondsPerPoint(velocityX: velocityX))
        case .ended:
            isRemotePanning = false
            panIsScrubbing = false
        }
    }

    /// Scrub gain. A slow full-width swipe covers ~12 % of the runtime (at least 90 s), so a few
    /// slow swipes reach any scene in an episode; faster swipes accelerate up to 5× for films.
    private func scrubSecondsPerPoint(velocityX: CGFloat) -> Double {
        let fullSwipePoints = 1500.0
        let base = max(90, effectiveDuration * 0.12) / fullSwipePoints
        let speed = Double(abs(velocityX))
        let acceleration = 1 + min(4, pow(speed / 1800, 1.6))
        return base * acceleration
    }

    private func nudgeScrub(by delta: Double) {
        guard effectiveDuration > 0 else { return }
        scrubTarget = clampedTime((scrubTarget ?? currentTime) + delta)
        hudFocus = .timeline
    }

    private func clampedTime(_ seconds: Double) -> Double {
        let upper = effectiveDuration > 0 ? effectiveDuration : .greatestFiniteMagnitude
        return min(max(0, seconds), upper)
    }

    /// Select / Play on a preview: jump there and resume, like AVKit and Infuse.
    private func commitScrub() {
        guard let target = scrubTarget else { return }
        scrubTarget = nil
        guard togetherSync.mayControl() else { return }
        // The engine starts the film over when told to play from its last half second.
        let position = effectiveDuration > 1 ? min(target, effectiveDuration - 1) : target
        pendingSeekTarget = position
        seekTask?.cancel()
        let inRoom = togetherSync.isActive
        seekTask = Task {
            await seek(to: position)
            if pendingSeekTarget == position {
                pendingSeekTarget = nil
            }
            // In a room, play goes through the room so everyone starts together.
            if !inRoom { engine?.play() }
        }
        if inRoom {
            togetherSync.noteLocalSeek(to: position, immediate: true, thenPlay: true)
        }
    }

    private func handleExitCommand() {
        // Menu on the pause synopsis brings the controls back rather than closing the player.
        if consumeInputForPauseSynopsis() { return }
        if showTogetherPanel {
            withAnimation(.easeOut(duration: 0.25)) { showTogetherPanel = false }
            return
        }
        if isInTogetherLobby {
            closePlayer()
            return
        }
        if let phase = upNextPhase {
            dismissUpNext(phase)
            return
        }
        if isPictureOver {
            closePlayer()
            return
        }
        if isScrubbing {
            // Back out of the preview: stay on the paused frame.
            scrubTarget = nil
            return
        }
        if skipState.countdownRemaining != nil {
            cancelAutoSkip()
            return
        }
        if showInfoPanel {
            withAnimation(.easeOut(duration: 0.25)) { showInfoPanel = false }
            scheduleHUDAutoHide()
            return
        }
        if isHUDVisible && playerState == .playing {
            withAnimation(.easeOut(duration: 0.2)) { isHUDVisible = false }
            return
        }
        closePlayer()
    }

    /// Puts focus wherever the current HUD state expects it, so the Siri Remote never
    /// ends up without a focused target.
    /// Opens the swipe-down panel on its first tab (Info), like AVKit.
    private func openInfoPanel(animated: Bool) {
        selectedInfoTab = availableInfoTabs.first ?? .info
        if animated {
            withAnimation(.easeOut(duration: 0.25)) { showInfoPanel = true }
        } else {
            showInfoPanel = true
        }
    }

    private func restoreFocus() {
        if showTogetherPanel || isInTogetherLobby || isAtTogetherEnd {
            // The panel, lobby or end screen controls hold focus (they pull focus onto themselves when they appear).
            return
        }
        if hasBlockingPlaybackError {
            if cardFocus == nil { cardFocus = stoppedByAdmin || initError != nil ? .close : .retry }
            return
        }
        if isHUDShown {
            if showInfoPanel, !availableInfoTabs.isEmpty {
                let tabs = availableInfoTabs
                hudFocus = .infoTab(tabs.contains(selectedInfoTab) ? selectedInfoTab : tabs[0])
            } else {
                hudFocus = .timeline
            }
        } else if isUpNextVisible {
            if upNextFocus == nil { upNextFocus = .playNow }
        } else {
            hudFocus = activeSkipSegment != nil && !isPictureOver ? .skipChapter : .surface
        }
    }

    private func showHUDTemporarily() {
        guard !isUpNextVisible else { return }
        if showPauseSynopsis {
            dismissPauseSynopsis()
            return
        }
        withAnimation(.easeOut(duration: 0.2)) {
            isHUDVisible = true
        }
        scheduleHUDAutoHide()
    }

    private func scheduleHUDAutoHide() {
        hudHideTask?.cancel()
        pauseIdleGeneration &+= 1
        guard playerState == .playing, !showInfoPanel, !showTogetherPanel else { return }
        hudHideTask = Task {
            try? await Task.sleep(for: .seconds(4.5))
            if Task.isCancelled { return }
            if playerState == .playing && !showInfoPanel && !showTogetherPanel {
                withAnimation(.easeOut(duration: 0.25)) {
                    isHUDVisible = false
                }
            }
        }
    }

    // MARK: - Pause Synopsis

    /// The armed idle countdown: once the paused controls have sat untouched for the delay, they
    /// fade out and the synopsis settles in. Re-created (so restarted) on every interaction.
    private func runPauseSynopsisIdle() async {
        guard pauseSynopsisIdleKey.isArmed else { return }
        try? await Task.sleep(for: PlayerPauseSynopsis.idleDelay)
        guard !Task.isCancelled, pauseSynopsisIdleKey.isArmed else { return }
        withAnimation(reduceMotion ? LuneMotion.reducedDissolve : LuneMotion.settle) {
            showPauseSynopsis = true
            isHUDVisible = false
        }
    }

    /// Brings the controls back from the synopsis, focus on the scrubber; the idle countdown
    /// starts again from there.
    private func dismissPauseSynopsis(armsSwipeTail: Bool = false) {
        if armsSwipeTail { pauseSynopsisDismissedAt = .now }
        pauseIdleGeneration &+= 1
        withAnimation(LuneMotion.ui) {
            showPauseSynopsis = false
            isHUDVisible = true
        }
    }

    /// Call first in every remote handler. True when the input was spent dismissing the pause
    /// synopsis; the caller then does nothing else with it (Play/Pause also resumes). A swipe
    /// passes `armsSwipeTail`, because it delivers a pan and then a move: the trailing move is
    /// dropped by `isInPauseSynopsisSwipeTail`, and nothing else is.
    private func consumeInputForPauseSynopsis(armsSwipeTail: Bool = false) -> Bool {
        guard showPauseSynopsis else { return false }
        dismissPauseSynopsis(armsSwipeTail: armsSwipeTail)
        return true
    }

    /// The 0.4s after a swipe dismissed the synopsis, while its trailing move arrives.
    private var isInPauseSynopsisSwipeTail: Bool {
        Date.now.timeIntervalSince(pauseSynopsisDismissedAt) < 0.4
    }

    // MARK: - The End

    /// The stream has nothing more. That is the end of the film unless the server proves otherwise:
    /// no answer, "not sure" and an older server all mean it has ended.
    private func handleEnded() async {
        guard !failureProbe.isActive, endFailure == nil, !didFinish else { return }
        startupCheckTask?.cancel()
        startupCheckTask = nil
        let token = loads.current
        let itemID = activeItemID
        if let plan, StreamEnding.isEarly(positionSeconds: watched.seconds, statedDurationMS: plan.durationMS) {
            failureProbe = .ended
            let failure = await session.client.streamFailure(
                streamPath: plan.streamURL,
                positionMS: StreamEnding.probePositionMS(seconds: watched.seconds)
            )
            // Closed or moved on meanwhile: that saved it as watched.
            guard loads.isCurrent(token), activeItemID == itemID else { return }
            failureProbe = .none
            // Seeking back, or Retry, set it going again.
            guard playerState == .ended else {
                pendingExitTogetherNotice = nil
                return
            }
            if let failure {
                await stopUnfinished(failure, plan: plan, token: token)
                return
            }
        }
        didFinish = true
        await syncProgressNow(forceCompleted: true)
        guard loads.isCurrent(token), activeItemID == itemID else { return }
        if nextEpisode != nil, autoplayNextEnabled, !upNextDismissed {
            // Up Next counts down over the last frame, then plays the next episode.
            pendingExitTogetherNotice = nil
            playbackEnded = true
        } else if together.activeSession == nil {
            if let notice = pendingExitTogetherNotice {
                pendingExitTogetherNotice = nil
                router.showNotice(notice)
            }
            closePlayer()
        }
    }

    /// Asks the server whether a playback/load error came from a damaged or missing file before
    /// falling back to a generic failure card.
    private func handlePlaybackError(_ fallbackMessage: String, plan currentPlan: PlaybackPlan?, token: Int, itemID: String) async {
        guard loads.isCurrent(token), activeItemID == itemID,
              endFailure == nil, !stoppedByAdmin, !failureProbe.isActive else { return }
        startupCheckTask?.cancel()
        startupCheckTask = nil
        if let currentPlan, currentPlan.itemID == itemID {
            failureProbe = .error
            let failure = await session.client.streamFailure(
                streamPath: currentPlan.streamURL,
                positionMS: StreamEnding.probePositionMS(seconds: watched.seconds)
            )
            guard loads.isCurrent(token), activeItemID == itemID else { return }
            failureProbe = .none
            if let failure {
                await stopUnfinished(failure, plan: currentPlan, token: token)
                return
            }
        }
        isEngineStarting = false
        let errorState: PlaybackState = .error(fallbackMessage)
        playerState = errorState
        togetherSync.noteEngineState(errorState)
    }

    /// When a resumed load sits without advancing a single frame (e.g. a cut-off file opened at or
    /// past its break), asks the server whether the file is proven damaged instead of staying black.
    private func scheduleStartupStallCheck(token: Int, itemID: String, plan currentPlan: PlaybackPlan, startSeconds: Double) {
        startupCheckTask?.cancel()
        guard StreamEnding.shouldCheckStartupStall(
            startSeconds: startSeconds,
            playedSeconds: watched.playedSeconds,
            statedDurationMS: currentPlan.durationMS
        ) else { return }
        startupCheckTask = Task {
            try? await Task.sleep(for: .seconds(StreamEnding.startupStallCheckDelaySeconds))
            guard !Task.isCancelled,
                  loads.isCurrent(token),
                  activeItemID == itemID,
                  endFailure == nil,
                  !stoppedByAdmin,
                  !failureProbe.isActive,
                  !didFinish,
                  !isInTogetherLobby,
                  !isUserPaused,
                  watched.playedSeconds == 0,
                  playerState != .ended else { return }
            let failure = await session.client.streamFailure(
                streamPath: currentPlan.streamURL,
                positionMS: StreamEnding.probePositionMS(seconds: watched.seconds)
            )
            guard !Task.isCancelled,
                  loads.isCurrent(token),
                  activeItemID == itemID,
                  endFailure == nil,
                  !stoppedByAdmin,
                  !failureProbe.isActive,
                  !didFinish,
                  watched.playedSeconds == 0 else { return }
            if let failure {
                await stopUnfinished(failure, plan: currentPlan, token: token)
            }
        }
    }

    /// Says what happened, and keeps the film in Continue Watching where it broke off.
    private func stopUnfinished(_ failure: StreamFailure, plan: PlaybackPlan, token: Int) async {
        startupCheckTask?.cancel()
        startupCheckTask = nil
        progressSyncTask?.cancel()
        isEngineStarting = false
        pendingExitTogetherNotice = nil
        endFailure = failure
        engine?.stop(resetDisplayCriteria: false)
        let itemID = activeItemID
        await applyDetailIfNeeded(for: itemID, token: token)
        guard loads.isCurrent(token), activeItemID == itemID else { return }
        let mark = StreamEnding.watchedMark(
            playedSeconds: watched.playedSeconds,
            durationSeconds: Double(plan.durationMS) / 1000.0,
            segments: resolvedSegments,
            wasWatched: loads.wasWatched(itemID)
        )
        _ = try? await session.client.updateProgress(
            itemID: itemID,
            positionMS: Int64(watched.seconds * 1000),
            completed: mark,
            sessionID: plan.sessionID
        )
    }

    /// Applies the active load's detail fetch once so `wasWatched` is known before saving a failure.
    private func applyDetailIfNeeded(for itemID: String, token: Int) async {
        guard (loads.wasWatched(itemID) == nil || itemDetail?.id != itemID),
              let fetchTask = detailTask else { return }
        if let loaded = await fetchTask.value, loads.isCurrent(token), activeItemID == itemID {
            itemDetail = loaded
            loads.noteOpened(itemID, alreadyWatched: loaded.progress?.completed == true)
            let provider = artworkProvider
            let scale = displayScale
            Task { await PlayerInfoTabView.warmPoster(for: loaded, provider: provider, displayScale: scale) }
            if activeTitle == nil {
                activeTitle = loaded.title
            }
        }
    }

    private func retry() {
        load(from: loads.retry(activeItemID, positionSeconds: endFailure != nil ? watched.seconds : currentTime))
    }

    /// The room has gone back from the end. A film that has ended can't be moved, only opened again.
    private func replay(fromMS positionMS: Int64) {
        var start = loads.retry(activeItemID, positionSeconds: 0)
        start.positionMS = positionMS
        playbackEnded = false
        load(from: start)
    }

    private func load(from start: PlayerStart) {
        Task {
            await loadItem(
                itemID: start.itemID,
                startPositionMS: start.positionMS,
                preferredAudioStreamIndex: start.audioStreamIndex,
                subtitleStart: start.subtitle,
                maxBitrate: selectedMaxBitrate
            )
        }
    }

    private func closePlayer() {
        router.dismissPlayback(afterSaving: teardownAndStop(resetDisplayCriteria: true))
    }

    // MARK: - Playback Lifecycle

    private func startInitialPlayback() async {
        do {
            let shared = try AetherEngineHolder.shared.engine()
            engine = shared
            togetherSync.engine = shared
            togetherSync.isUserScrubbing = { scrubTarget != nil }
            togetherSync.playedTo = { watched.seconds }
            togetherSync.onReplay = { replay(fromMS: $0) }
            togetherSync.onFollowItem = { itemID, startMS in
                Task { await followRoomItem(itemID, startPositionMS: startMS) }
            }
        } catch {
            initError = error.plainMessage
            return
        }

        activeItemID = request.itemID
        activeTitle = request.title
        selectedMaxBitrate = session.currentUser?.preferences.maxBitrate
        upNextDismissed = false
        upNextCountdown = nil
        playbackEnded = false
        stoppedByAdmin = false
        pendingExitTogetherNotice = nil
        streamOffsetSeconds = 0
        togetherSync.streamOffsetSeconds = 0
        loads.reopen()

        await loadItem(
            itemID: request.itemID,
            startPositionMS: request.startPositionMs,
            preferredAudioStreamIndex: request.audioStreamIndex,
            subtitleStart: SubtitleStart(requestID: request.subtitleID),
            maxBitrate: selectedMaxBitrate
        )
    }

    private func loadItem(
        itemID: String,
        startPositionMS: Int64?,
        preferredAudioStreamIndex: Int?,
        subtitleStart: SubtitleStart,
        maxBitrate: Int64?
    ) async {
        guard let engine, let token = loads.begin(PlayerStart(
            itemID: itemID,
            positionMS: startPositionMS,
            audioStreamIndex: preferredAudioStreamIndex,
            subtitle: subtitleStart
        )) else { return }
        endFailure = nil
        failureProbe = .none
        pendingExitTogetherNotice = nil
        didFinish = false
        togetherSync.noteStreamReloading()
        startupCheckTask?.cancel()
        startupCheckTask = nil
        detailTask?.cancel()
        progressSyncTask?.cancel()
        seekTask?.cancel()
        pendingSeekTarget = nil
        scrubTarget = nil
        isUserPaused = false
        playerState = .loading

        let fetchTask = Task { [client = session.client] in
            try? await client.itemDetail(id: itemID)
        }
        detailTask = fetchTask

        // A saved limit only converts titles above it (or whose bitrate isn't known).
        let sourceBitrate = maxBitrate == nil ? nil : await fetchTask.value?.bitrate
        let caps = await AppleTVCapabilities.probeForAether(
            maxBitrate: maxBitrate,
            startPositionMS: startPositionMS,
            forceTranscode: QualityLimit.needsConversion(limit: maxBitrate, sourceBitrate: sourceBitrate) ? true : nil
        )

        var negotiatedPlan: PlaybackPlan?
        do {
            let clockPlan = try await session.client.negotiateOnTitleClock(itemID: itemID, capabilities: caps)
            let negotiated = clockPlan.plan
            guard let streamURL = await session.client.resolveURL(negotiated.streamURL) else {
                playerState = .error(PlainMessages.somethingWrong)
                return
            }
            guard loads.isCurrent(token) else {
                abandon(negotiated)
                return
            }

            negotiatedPlan = negotiated
            plan = negotiated
            let resumeSec = clockPlan.startSeconds(requestedStartMS: startPositionMS)
            let engineStartSec = clockPlan.engineStartPosition(requestedStartMS: startPositionMS)

            // Register sidecar subtitles from Lune so they appear alongside embedded MKV tracks.
            var externalSubs: [ExternalSubtitleTrack] = []
            var sidecarPositions: [Int: Int] = [:] // catalog index -> position in externalSubs
            for sub in negotiated.subtitles where sub.source == "sidecar" {
                if let subURL = await session.client.resolveURL(sub.url) {
                    sidecarPositions[sub.index] = externalSubs.count
                    externalSubs.append(
                        ExternalSubtitleTrack(
                            url: subURL,
                            name: sub.label.isEmpty ? DetailFormatting.languageDisplayName(sub.language) : sub.label,
                            language: sub.language,
                            isForced: sub.forced == true,
                            isDefault: false
                        )
                    )
                }
            }

            var audioStream = preferredAudioStreamIndex
            if audioStream == nil, negotiated.mode == "direct" {
                audioStream = negotiated.selectedAudioIndex
            }

            let bridgePreference = AudioBridgePreference.current
            var options = LoadOptions()
            options.audioBridgeMode = bridgePreference.aetherMode
            options.audioShaping = AetherDolbyLPCMBridge.shaping(
                forPlan: negotiated,
                selectedAudioIndex: audioStream,
                bridgePreference: bridgePreference
            )
            options.externalSubtitles = externalSubs
            // In a Watch Together room the room decides when to play: mount paused and let the
            // sync loop start it on the shared timeline.
            options.autoplay = together.activeSession == nil
            // Start on the tracks the server picked from the user's preferences (it applies the
            // anime Sub/Dub choice to anime only), unless the viewer chose one explicitly.
            options.initialSubtitleTrackID = subtitleStart.initialTrackID(
                plan: negotiated,
                sidecarPositions: sidecarPositions
            )

            guard loads.isCurrent(token) else {
                abandon(negotiated)
                return
            }
            // Seed watched and the stream offset right before `engine.load` so ticks from the
            // outgoing stream keep its offset until handoff, and an immediate end or failure at
            // the resume point asks the server about that position rather than 0:00.
            streamOffsetSeconds = clockPlan.streamOffsetSeconds
            togetherSync.streamOffsetSeconds = clockPlan.streamOffsetSeconds
            watched = WatchedPosition(startSeconds: resumeSec ?? streamOffsetSeconds)
            loads.willLoad()
            try await engine.load(
                url: streamURL,
                startPosition: engineStartSec,
                options: options,
                audioSourceStreamIndex: audioStream.map(Int32.init)
            )

            guard loads.isCurrent(token) else {
                // Closed while the engine was starting: silence it, unless another player has it now.
                if loads.isClosed, loads.ownsEngine { engine.stop(resetDisplayCriteria: true) }
                return
            }
            loads.didLoad(itemID)
            togetherSync.noteStreamLoaded()
            if endFailure == nil, !didFinish, !stoppedByAdmin, !failureProbe.isActive {
                if engine.state == .ended {
                    await handleEnded()
                } else if case .error(let message) = engine.state {
                    await handlePlaybackError(message, plan: negotiated, token: token, itemID: itemID)
                } else {
                    startPeriodicProgressSync()
                    prefetchNextEpisode(itemID: itemID)
                    showHUDTemporarily()
                    scheduleStartupStallCheck(token: token, itemID: itemID, plan: negotiated, startSeconds: resumeSec ?? 0)
                }
            }
        } catch {
            // A cancelled request is not a playback failure (the load was superseded or abandoned).
            guard !error.isCancellation, loads.isCurrent(token) else { return }
            await handlePlaybackError(
                error.plainMessage ?? PlainMessages.somethingWrong,
                plan: negotiatedPlan,
                token: token,
                itemID: itemID
            )
        }

        await applyDetailIfNeeded(for: itemID, token: token)
    }

    typealias SubtitleStart = AetherSubtitleStart

    /// Ends a server session that was made ready for a load nobody is waiting for any more.
    private func abandon(_ negotiated: PlaybackPlan) {
        if plan?.sessionID == negotiated.sessionID { plan = nil }
        let client = session.client
        Task.detached { try? await client.stopPlaybackSession(sessionID: negotiated.sessionID) }
    }

    // MARK: - Skip Segments

    private func updateSkipState() {
        let state = skipTracker.update(
            positionMS: Int64(max(0, currentTime) * 1000.0),
            durationMS: Int64(effectiveDuration * 1000.0),
            policy: autoSkipPolicy
        )
        if state != skipState { skipState = state }
        if state.shouldSkipNow, let segment = state.segment {
            // In a room only the host auto-skips (it moves everyone); others would each send a
            // seek, or be refused in host-only rooms. Their Skip pill still works by hand.
            if let membership = together.activeSession, !membership.isHost { return }
            performSkip(segment, automatic: true)
        }
    }

    /// Skips `segment`: seeks past it, or for credits that run to the end, plays the next
    /// episode (or seeks to the end so the `.ended` handler finishes playback).
    private func performSkip(_ segment: SkipSegment, automatic: Bool = false) {
        if togetherSync.isActive && !automatic && !togetherSync.mayControl() { return }
        skipTracker.markHandled(segment)
        let endsPlayback = segment.isCredits && segment.reachesEnd(durationMS: Int64(effectiveDuration * 1000.0))
        updateSkipState()
        if endsPlayback, let next = nextEpisode, !upNextDismissed {
            Task { await playNextEpisode(next, automatic: automatic) }
            return
        }
        var target = Double(segment.endMS) / 1000.0
        if effectiveDuration > 1 { target = min(target, effectiveDuration - 0.5) }
        Task { await seek(to: target) }
        togetherSync.noteLocalSeek(to: target, immediate: true)
    }

    /// Cancels a running auto-skip countdown, leaving the Skip button.
    private func cancelAutoSkip() {
        guard let segment = skipState.segment else { return }
        skipTracker.markHandled(segment)
        updateSkipState()
    }

    private func seek(to seconds: Double) async {
        guard let engine else { return }
        watched.seek(to: seconds)
        if streamOffsetSeconds > 0 {
            let localTarget = seconds - streamOffsetSeconds
            let localLimit = max(duration, max(0, clock.bufferedTime - streamOffsetSeconds))
            if localTarget >= 0, localLimit > 0, localTarget <= localLimit {
                await engine.seek(to: localTarget)
                await syncProgressNow()
                return
            }
            load(from: PlayerStart(
                itemID: activeItemID,
                positionMS: Int64(max(0, seconds) * 1000.0),
                audioStreamIndex: activeAudioTrackIndex,
                subtitle: activeSubtitleTrackIndex.map(SubtitleStart.engineTrack) ?? .off
            ))
            return
        }
        await engine.seek(to: seconds)
        await syncProgressNow()
    }

    /// Watch credits: the episode goes back full screen and plays on. After the end of the
    /// file (Cancel) there is nothing left to watch, so the player closes.
    private func dismissUpNext(_ phase: UpNextPhase) {
        upNextDismissed = true
        upNextCountdown = nil
        cancelAutoSkip()
        if phase == .ended && together.activeSession == nil {
            closePlayer()
        }
    }

    private func playNextEpisode(_ next: MediaItemSummaryDTO, automatic: Bool = false) async {
        if togetherSync.isActive {
            // In a room the next episode is everyone's: ask the room, and the player follows it
            // (`followRoomItem`) like every other member's. Repeated requests are no-ops.
            togetherSync.requestSetItem(next.id, silent: automatic)
            return
        }
        let finishedItemID = activeItemID
        let finishedPositionMS = Int64(max(0, currentTime) * 1000.0)
        upNextDismissed = false
        upNextCountdown = nil
        playbackEnded = false
        activeItemID = next.id
        activeTitle = next.title
        itemDetail = nil
        nextEpisode = nil

        // Moving on to the next episode means this one is finished: mark it watched before
        // stopping its session, so the watched count and Next Up move on. Otherwise it keeps
        // the last periodic sync (often ~80% from the credits) and reads as unwatched.
        let client = session.client
        let oldSession = plan?.sessionID
        plan = nil
        Task.detached {
            _ = try? await client.updateProgress(
                itemID: finishedItemID,
                positionMS: finishedPositionMS,
                completed: true,
                sessionID: oldSession
            )
            if let oldSession {
                try? await client.stopPlaybackSession(sessionID: oldSession)
            }
        }
        engine?.stop(resetDisplayCriteria: false)
        streamOffsetSeconds = 0
        togetherSync.streamOffsetSeconds = 0

        await loadItem(
            itemID: next.id,
            startPositionMS: 0,
            preferredAudioStreamIndex: nil,
            subtitleStart: .serverDefault,
            maxBitrate: selectedMaxBitrate
        )
    }

    /// Switches to the item a Watch Together room moved to, at the shared position.
    private func followRoomItem(_ itemID: String, startPositionMS: Int64) async {
        guard itemID != activeItemID else { return }
        let previousItemID = activeItemID
        let isSavable = loads.hasLoaded(previousItemID) && endFailure == nil
        let previousPositionMS = isSavable ? Int64(max(0, currentTime) * 1000.0) : 0
        let previousCompleted = didFinish || isCheckingEnd
            || (effectiveDuration > 0 && (currentTime / effectiveDuration) >= StreamEnding.watchedFraction)
        let previousSession = plan?.sessionID
        upNextDismissed = false
        upNextCountdown = nil
        playbackEnded = false
        activeItemID = itemID
        activeTitle = nil
        itemDetail = nil
        nextEpisode = nil

        let client = session.client
        Task.detached {
            if previousPositionMS > 0 {
                _ = try? await client.updateProgress(
                    itemID: previousItemID,
                    positionMS: previousPositionMS,
                    completed: previousCompleted ? true : nil,
                    sessionID: previousSession
                )
            }
            if let previousSession {
                try? await client.stopPlaybackSession(sessionID: previousSession)
            }
        }
        engine?.stop(resetDisplayCriteria: false)
        plan = nil
        streamOffsetSeconds = 0
        togetherSync.streamOffsetSeconds = 0

        await loadItem(
            itemID: itemID,
            startPositionMS: max(0, startPositionMS),
            preferredAudioStreamIndex: nil,
            subtitleStart: .serverDefault,
            maxBitrate: selectedMaxBitrate
        )
    }

    // MARK: - Watch Together

    private func toggleTogetherPanel() {
        withAnimation(.easeOut(duration: 0.25)) {
            showInfoPanel = false
            showTogetherPanel.toggle()
        }
    }

    private func leaveTogether() {
        withAnimation(.easeOut(duration: 0.25)) { showTogetherPanel = false }
        togetherSync.bind(nil)
        Task { await together.leave() }
    }

    /// Handles a room membership that closed from the server's side. On the end screen the player
    /// closes with the room, so the reason moves to the shell's notice banner instead of vanishing
    /// with the player.
    private func consumeClosedTogetherSession() {
        guard let reason = together.session?.closedReason else { return }
        let notice = TogetherText.closedNotice(for: reason)
        togetherSync.handleClosed(reason)
        together.discardClosedSession()
        if isAtEnd {
            if let notice { router.showNotice(notice) }
            if !loads.isClosed { closePlayer() }
        } else if playerState == .ended && isCheckingEnd {
            pendingExitTogetherNotice = notice
        }
    }

    /// Stops playback and saves where it got to. The task ends once that is saved; nil when the
    /// player had already been closed.
    @discardableResult
    private func teardownAndStop(resetDisplayCriteria: Bool) -> Task<Void, Never>? {
        guard loads.close() else { return nil }
        startupCheckTask?.cancel()
        startupCheckTask = nil
        detailTask?.cancel()
        detailTask = nil
        hudHideTask?.cancel()
        progressSyncTask?.cancel()

        let sessionIDToStop = plan?.sessionID
        let itemIDToSync = activeItemID
        // Nothing to save while the clock still belongs to the title before, or once a broken-off
        // stream has saved its own position.
        let isSavable = loads.hasLoaded(activeItemID) && endFailure == nil
        let finalPositionMS = isSavable ? Int64(max(0, currentTime) * 1000.0) : 0
        let isCompleted = didFinish || isCheckingEnd
            || (effectiveDuration > 0 && (currentTime / effectiveDuration) >= StreamEnding.watchedFraction)
        let client = session.client

        engine?.stop(resetDisplayCriteria: resetDisplayCriteria)
        plan = nil

        return Task.detached {
            if finalPositionMS > 0 {
                _ = try? await client.updateProgress(
                    itemID: itemIDToSync,
                    positionMS: finalPositionMS,
                    completed: isCompleted ? true : nil,
                    sessionID: sessionIDToStop
                )
            }
            if let sessionIDToStop {
                try? await client.stopPlaybackSession(sessionID: sessionIDToStop)
            }
        }
    }

    private func startPeriodicProgressSync() {
        progressSyncTask?.cancel()
        progressSyncTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if Task.isCancelled { return }
                await syncProgressNow()
            }
        }
    }

    private func syncProgressNow(forceCompleted: Bool = false) async {
        guard let sessionID = plan?.sessionID, loads.hasLoaded(activeItemID), endFailure == nil else { return }
        let posMS = Int64(max(0, currentTime) * 1000.0)
        if !forceCompleted && abs(posMS - lastSyncedPositionMS) < 1000 {
            return
        }
        lastSyncedPositionMS = posMS
        do {
            let progress = try await session.client.updateProgress(
                itemID: activeItemID,
                positionMS: posMS,
                completed: forceCompleted ? true : nil,
                sessionID: sessionID
            )
            if progress.sessionStopped == true {
                engine?.stop(resetDisplayCriteria: true)
                stoppedByAdmin = true
            }
        } catch {
            // Keep active playback uninterrupted on transient sync errors.
        }
    }

    private func prefetchNextEpisode(itemID: String) {
        Task {
            if let next = try? await session.client.nextEpisode(itemID: itemID), activeItemID == itemID {
                nextEpisode = next
            }
        }
    }

}

// MARK: - Non-Blinking UIKit Menu Button (tvOS 26 / AetherEngine#29)

private struct AetherMenuItem: Equatable {
    let id: String
    let title: String
    let isSelected: Bool
    let action: @MainActor () -> Void

    static func == (lhs: AetherMenuItem, rhs: AetherMenuItem) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.isSelected == rhs.isSelected
    }
}

private struct AetherTrackMenuButton: UIViewRepresentable {
    let title: String
    let systemImage: String
    let items: [AetherMenuItem]
    /// Extra submenu below the items (the Subtitles menu's "Subtitle style").
    var trailingMenu: UIMenu? = nil
    /// Rebuilds the menu when the trailing submenu's state changes.
    var trailingKey: SubtitleStyle? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: systemImage)
        config.cornerStyle = .capsule
        config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.14)
        config.baseForegroundColor = UIColor(LuneColor.ink)

        let button = UIButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = title
        context.coordinator.currentItems = items
        context.coordinator.currentTrailingKey = trailingKey
        button.menu = buildMenu(from: items)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        guard context.coordinator.currentItems != items
            || context.coordinator.currentTrailingKey != trailingKey else { return }
        context.coordinator.currentItems = items
        context.coordinator.currentTrailingKey = trailingKey
        button.menu = buildMenu(from: items)
    }

    private func buildMenu(from items: [AetherMenuItem]) -> UIMenu {
        let actions = items.map { item in
            UIAction(title: item.title, state: item.isSelected ? .on : .off) { _ in
                Task { @MainActor in
                    item.action()
                }
            }
        }
        guard let trailingMenu else {
            return UIMenu(title: title, children: actions)
        }
        return UIMenu(title: title, children: [
            UIMenu(options: .displayInline, children: actions),
            trailingMenu,
        ])
    }

    final class Coordinator {
        var currentItems: [AetherMenuItem] = []
        var currentTrailingKey: SubtitleStyle?
    }
}

// MARK: - Player Format Pill

/// Borderless Liquid Glass capsule for the transport bar's content badges. Unlike
/// `LuneGlassPill` it draws no hairline stroke, so it reads as pure glass over video.
private struct PlayerFormatPill: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .tracking(0.3)
            .luneTabular()
            .foregroundStyle(LuneColor.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .glassEffect(.regular, in: Capsule())
    }
}
