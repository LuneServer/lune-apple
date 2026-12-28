import AetherEngine
import AVKit
import MediaPlayer
import SwiftUI
import LuneKit
import LuneUI

/// Full-screen playback on iPhone and iPad, powered by `AetherEngine` (the same engine and data
/// rules as the Apple TV player): Direct Play with server-negotiated fallback, sidecar + embedded
/// subtitles with the synced subtitle style, skip segments with auto-skip, Up Next with the shared
/// countdown rules, progress sync every 10 s and on exit, an admin stop, Picture in Picture,
/// AirPlay, and a Now Playing card with lock-screen controls.
///
/// Touch controls: tap toggles the HUD, double-tap the left / right half skips 10 s, and the
/// scrubber previews trickplay thumbnails while dragging.
struct LunePlayerView: View {
    let request: PlaybackLaunchRequest

    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.luneArtworkFetcher) private var artworkFetcher
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    @State private var engine: AetherEngine?
    @State private var initError: String?

    @State private var activeItemID: String
    @State private var activeTitle: String?
    @State private var itemDetail: MediaItemDetailDTO?
    @State private var plan: PlaybackPlan?
    @State private var selectedMaxBitrate: Int64?
    /// A style picked in the Subtitles menu, shown at once while it saves.
    @State private var pickedSubtitleStyle: SubtitleStyle?

    // Engine state mirrored through Combine.
    @State private var playerState: PlaybackState = .idle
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

    // HUD, scrubbing, Up Next.
    @State private var isHUDVisible = true
    @State private var pendingSeekTarget: Double?
    /// The time being previewed while the scrubber is dragged; nil when not scrubbing.
    @State private var scrubTarget: Double?
    @State private var trickplay = TrickplayPreviewStore()
    @State private var seekTask: Task<Void, Never>?
    @State private var hudHideTask: Task<Void, Never>?
    @State private var progressSyncTask: Task<Void, Never>?
    @State private var lastSyncedPositionMS: Int64 = -1
    @State private var nextEpisode: MediaItemSummaryDTO?
    @State private var upNextDismissed = false
    @State private var upNextCountdown: Int?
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
    @State private var skipFeedback: SkipFeedback?
    @State private var pip = PlayerPictureInPicture()
    @State private var showInfoSheet = false
    /// Where Up Next shrinks the picture, measured from the screen and its safe area.
    @State private var upNextLayout = UpNextPictureLayout.standard
    /// An Audio & Subtitles or Quality menu is open: the HUD stays up under it.
    @State private var isMenuOpen = false
    /// Paused with the controls idle, they give way to the title and synopsis.
    @State private var showPauseSynopsis = false
    /// Bumped on every interaction, so the pause synopsis's idle countdown starts over.
    @State private var pauseIdleGeneration = 0

    private struct SkipFeedback: Equatable {
        let forward: Bool
        let id = UUID()
    }

    init(request: PlaybackLaunchRequest) {
        self.request = request
        _activeItemID = State(initialValue: request.itemID)
        _activeTitle = State(initialValue: request.title)
    }

    // MARK: - Derived State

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
        if let chapters = plan?.chapters, !chapters.isEmpty { return chapters }
        return itemDetail?.chapters ?? []
    }

    /// Skip segments from the plan (chapters + TheIntroDB / IntroDB), else skippable chapters.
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

    private var autoSkipPolicy: AutoSkipPolicy {
        AutoSkipPolicy(
            preferences: session.currentUser?.preferences,
            isEpisode: itemDetail?.kind == "episode" || nextEpisode != nil,
            canAdvanceToNext: nextEpisode != nil && autoplayNextEnabled && !upNextDismissed
        )
    }

    private var activeSkipSegment: SkipSegment? {
        isUpNextVisible ? nil : skipState.segment
    }

    private var skipPillLabel: String {
        guard let segment = skipState.segment else { return "Skip" }
        return skipState.countdownRemaining.map { segment.countdownLabel($0) } ?? segment.skipLabel
    }

    private var upNextPhase: UpNextPhase? {
        guard nextEpisode != nil, autoplayNextEnabled, !upNextDismissed, !hasStoppedForGood else { return nil }
        if playbackEnded { return .ended }
        return isInCredits ? .credits : nil
    }

    /// A card says why the video stopped.
    private var hasStoppedForGood: Bool {
        if stoppedByAdmin || endFailure != nil { return true }
        if case .error = playerState { return true }
        return false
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

    private var isUpNextVisible: Bool { upNextPhase != nil }

    /// A credits auto-skip countdown (5 s) replaces the slower Up Next one.
    private var upNextDisplayedCountdown: (seconds: Int?, total: Int) {
        if skipState.endsPlayback, let remaining = skipState.countdownRemaining {
            return (remaining, SkipSegmentTracker.countdownSeconds)
        }
        return (upNextCountdown, upNextPhase?.countdownSeconds ?? UpNextTiming.creditsCountdownSeconds)
    }

    /// For handlers and tasks. `body` must not read it: see `PlayerClock`.
    private var currentTime: Double { clock.time }

    private var displayTime: Double {
        scrubTarget ?? pendingSeekTarget ?? currentTime
    }

    private var videoSize: CGSize? {
        if let width = itemDetail?.videoWidth, let height = itemDetail?.videoHeight, width > 0, height > 0 {
            return CGSize(width: CGFloat(width), height: CGFloat(height))
        }
        return nil
    }

    private var isPlaying: Bool { playerState == .playing }

    // MARK: Pause synopsis

    private var pauseSynopsis: PlayerPauseSynopsis? {
        PlayerPauseSynopsis(
            detail: itemDetail,
            fallbackTitle: activeTitle,
            positionSeconds: currentTime,
            durationSeconds: effectiveDuration
        )
    }

    /// Settled on a paused frame with no menu, sheet, scrub or Up Next in play. The synopsis may
    /// show (or keep showing) only while this holds.
    private var isPauseSynopsisAllowed: Bool {
        playerState == .paused
            && !isBuffering
            && scrubTarget == nil
            && pendingSeekTarget == nil
            && !isMenuOpen
            && !showInfoSheet
            && !isUpNextVisible
            && activeSkipSegment == nil
            && !stoppedByAdmin
            && endFailure == nil
            && !pip.isActive
            // VoiceOver users keep their controls.
            && !voiceOverEnabled
            && pauseSynopsis != nil
    }

    private var pauseSynopsisIdleKey: PlayerPauseSynopsis.IdleKey {
        PlayerPauseSynopsis.IdleKey(
            isArmed: isPauseSynopsisAllowed && isHUDVisible && !showPauseSynopsis,
            generation: pauseIdleGeneration
        )
    }

    private var isPauseSynopsisVisible: Bool {
        showPauseSynopsis && isPauseSynopsisAllowed && !isHUDVisible
    }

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
            } else if track.channels > 2, let channels = DetailFormatting.audioChannelsLabel(track.channels) {
                pills.append(channels)
            }
        }
        return pills
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let engine {
                if isUpNextVisible, let nextEpisode {
                    UpNextBackdrop(nextEpisode: nextEpisode)
                }

                AetherPlayerSurface(engine: engine)
                    .upNextPicture(isActive: isUpNextVisible, videoSize: videoSize, layout: upNextLayout)
                    .ignoresSafeArea()
                    .background(bindEngineObservers(engine))

                if !isUpNextVisible {
                    gestureLayer
                }

                if !isUpNextVisible {
                    PlayerClockReader(clock: clock) { clock in
                        AetherSubtitleOverlayView(
                            cues: subtitleCues,
                            sourceTime: clock.sourceTime,
                            videoSize: videoSize,
                            style: subtitleStyle
                        )
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }

                if let skipFeedback {
                    skipFeedbackView(skipFeedback)
                }

                if isHUDVisible && !isUpNextVisible && !hasStoppedForGood {
                    hud(engine: engine)
                        .transition(.opacity)
                }

                // Paused with the controls idle: title, meta line and synopsis over a Scrim Ink
                // fade. It sits above the tap zones, so the tap that dismisses it does nothing else.
                if isPauseSynopsisVisible, let pauseSynopsis {
                    PlayerPauseSynopsisView(synopsis: pauseSynopsis, onDismiss: dismissPauseSynopsis)
                        .transition(.opacity)
                }

                if let segment = activeSkipSegment, !hasStoppedForGood {
                    skipPill(segment)
                }

                if let phase = upNextPhase, let nextEpisode {
                    upNextOverlay(nextEpisode, phase: phase)
                }

                statusOverlay
            } else if let initError {
                errorCard(title: "Couldn't start the player", message: initError, canRetry: false)
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
        .onGeometryChange(for: UpNextPictureLayout.self) { proxy in
            UpNextPictureLayout.touch(safeAreaSize: proxy.size, safeArea: proxy.safeAreaInsets)
        } action: { upNextLayout = $0 }
        .background(clockWatchers)
        .preferredColorScheme(.dark)
        .statusBarHidden(!isHUDVisible)
        .persistentSystemOverlays(isHUDVisible ? .automatic : .hidden)
        .onAppear {
            OrientationLock.lockLandscapeForPlayback()
        }
        .onDisappear {
            teardownAndStop()
            OrientationLock.restore()
        }
        .task(id: request.id) {
            await startInitialPlayback()
        }
        .onChange(of: skipTrackerKey, initial: true) { _, _ in
            skipTracker.reset(segments: resolvedSegments)
            updateSkipState()
        }
        .onChange(of: plan?.trickplay) { _, info in
            trickplay.configure(info, fetcher: artworkFetcher)
        }
        .onChange(of: scrubTarget) { _, target in
            if let target { trickplay.prepare(aroundSeconds: target) }
        }
        .onChange(of: isUpNextVisible) { _, visible in
            if visible {
                hudHideTask?.cancel()
                scrubTarget = nil
            } else {
                upNextCountdown = nil
            }
        }
        .sheet(isPresented: $showInfoSheet, onDismiss: scheduleHUDAutoHide) {
            if let detail = itemDetail {
                PlayerClockReader(clock: clock) { _ in
                    PlayerInfoSheet(
                        item: detail,
                        plan: plan,
                        chapters: resolvedChapters,
                        currentTime: displayTime,
                        onSelectChapter: { chapter in
                            Task { await seek(to: Double(chapter.startMS) / 1000.0) }
                        }
                    )
                }
            }
        }
        .onChange(of: showInfoSheet) { _, isOpen in
            // Keep the HUD up while the sheet is open, so closing it lands back on the controls.
            if isOpen { hudHideTask?.cancel() }
        }
        .task(id: pauseSynopsisIdleKey) {
            await runPauseSynopsisIdle()
        }
        .onChange(of: isPauseSynopsisAllowed) { _, allowed in
            // Playback resumed (lock screen, PiP) or something else took the screen: drop the
            // synopsis, and bring the controls back if the frame is still paused.
            guard !allowed, showPauseSynopsis else { return }
            showPauseSynopsis = false
            if playerState == .paused && !isUpNextVisible {
                withAnimation(LuneMotion.ui) { isHUDVisible = true }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app (PiP or background audio keeps playing): save where we are.
            if phase == .background { Task { await syncProgressNow() } }
        }
        .onChange(of: playerState) { _, newState in
            switch newState {
            case .playing:
                didFinish = false
                scheduleHUDAutoHide()
            case .paused:
                hudHideTask?.cancel()
                withAnimation(.easeOut(duration: 0.2)) { isHUDVisible = true }
            default:
                break
            }
        }
    }

    private func bindEngineObservers(_ engine: AetherEngine) -> some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onReceive(engine.$state) { state in
                let previous = playerState
                if case .error(let message) = state, let currentPlan = plan, currentPlan.itemID == activeItemID,
                   endFailure == nil, !stoppedByAdmin {
                    if !failureProbe.isActive {
                        let token = loads.current
                        let itemID = activeItemID
                        Task { await handlePlaybackError(message, plan: currentPlan, token: token, itemID: itemID) }
                    }
                    return
                }
                playerState = state
                if state == .ended, previous != .ended, loads.hasLoaded(activeItemID) {
                    Task { await handleEnded() }
                }
            }
            .onReceive(engine.$playbackPhase) { phase in
                isEngineStarting = phase == .loading
            }
            .onReceive(engine.$isBuffering) { isBuffering = $0 }
            .onReceive(engine.clock.$currentTime) { clock.setTime(streamOffsetSeconds + $0) }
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

    // MARK: - Gestures

    /// Tap toggles the HUD; a double tap on either half skips 10 s that way.
    private var gestureLayer: some View {
        HStack(spacing: 0) {
            tapZone(forward: false)
            tapZone(forward: true)
        }
        .ignoresSafeArea()
    }

    private func tapZone(forward: Bool) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard !isUpNextVisible else { return }
                skip(by: forward ? 10 : -10)
                withAnimation(.easeOut(duration: 0.15)) { skipFeedback = SkipFeedback(forward: forward) }
            }
            .onTapGesture {
                guard !isUpNextVisible else { return }
                if isHUDVisible {
                    hudHideTask?.cancel()
                    withAnimation(.easeOut(duration: 0.2)) { isHUDVisible = false }
                } else {
                    showHUDTemporarily()
                }
            }
    }

    private func skipFeedbackView(_ feedback: SkipFeedback) -> some View {
        HStack {
            if feedback.forward { Spacer() }
            Label(feedback.forward ? "10 seconds forward" : "10 seconds back",
                  systemImage: feedback.forward ? "goforward.10" : "gobackward.10")
                .labelStyle(.iconOnly)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .padding(22)
                .glassEffect(.regular, in: Circle())
                .padding(.horizontal, 60)
            if !feedback.forward { Spacer() }
        }
        .allowsHitTesting(false)
        .transition(.opacity)
        .task(id: feedback.id) {
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { skipFeedback = nil }
        }
    }

    // MARK: - HUD

    private func hud(engine: AetherEngine) -> some View {
        ZStack {
            // Edge scrims keep the controls legible over bright frames.
            VStack(spacing: 0) {
                PlayerScrim.fade(to: 0.65, from: .bottom, to: .top)
                    .frame(height: 140)
                Spacer()
                PlayerScrim.fade(to: 0.75, from: .top, to: .bottom)
                    .frame(height: 200)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar(engine: engine)
                Spacer()
                transportControls
                Spacer()
                PlayerClockReader(clock: clock) { _ in bottomBar }
            }
            .padding(.horizontal, sizeClass == .regular ? 32 : 20)
            .padding(.vertical, 12)
        }
    }

    private func topBar(engine: AetherEngine) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 22, height: 22)
                    .padding(4)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Close")

            VStack(alignment: .leading, spacing: 2) {
                Text(itemDetail?.title ?? activeTitle ?? "")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                // Series and episode as a sentence-case line under the title, not a kicker above it.
                if let detail = itemDetail, detail.kind == "episode", let seriesTitle = detail.seriesTitle, !seriesTitle.isEmpty {
                    let code = DetailFormatting.episodeCode(
                        season: detail.seasonNumber,
                        episode: detail.episodeNumber,
                        absolute: detail.absoluteEpisodeNumber
                    )
                    Text([seriesTitle, code].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .luneTabular()
                        .lineLimit(1)
                }
                if !formatPills.isEmpty {
                    Text(formatPills.joined(separator: " · "))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.top, 2)

            Spacer(minLength: 8)

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if itemDetail != nil {
                        hudIconButton("info.circle", label: "Info") {
                            showInfoSheet = true
                        }
                    }

                    if pip.isPossible {
                        hudIconButton(pip.isActive ? "pip.exit" : "pip.enter", label: "Picture in Picture") {
                            pip.toggle()
                        }
                    }

                    AirPlayRouteButton()
                        .frame(width: 30, height: 30)
                        .padding(4)
                        .glassEffect(.regular.interactive(), in: Circle())
                        .accessibilityLabel("AirPlay")

                    if !audioTracks.isEmpty || !subtitleTracks.isEmpty {
                        tracksMenu(engine: engine)
                    }

                    qualityMenu
                }
            }
        }
    }

    private func hudIconButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            action()
            scheduleHUDAutoHide()
        }) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(width: 22, height: 22)
                .padding(4)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
    }

    private func tracksMenu(engine: AetherEngine) -> some View {
        Menu {
            Group {
                if !audioTracks.isEmpty {
                    Section("Audio") {
                        ForEach(audioTracks, id: \.id) { track in
                            checkButton(AetherTrackLabels.audioTitle(track), isOn: activeAudioTrackIndex == track.id) {
                                engine.selectAudioTrack(index: track.id)
                                loads.pickAudio(track.id)
                            }
                        }
                    }
                }
                if !subtitleTracks.isEmpty {
                    Section("Subtitles") {
                        checkButton("Off", isOn: activeSubtitleTrackIndex == nil) {
                            engine.clearSubtitle()
                            loads.pickSubtitle(.off)
                        }
                        ForEach(subtitleTracks, id: \.id) { track in
                            checkButton(AetherTrackLabels.subtitleTitle(track, plan: plan), isOn: activeSubtitleTrackIndex == track.id) {
                                engine.selectSubtitleTrack(index: track.id)
                                loads.pickSubtitle(.engineTrack(track.id))
                            }
                        }
                    }
                    subtitleStyleMenu
                }
            }
            .onPlayerMenuPresence(menuPresenceChanged)
        } label: {
            Image(systemName: activeSubtitleTrackIndex == nil ? "captions.bubble" : "captions.bubble.fill")
                .font(.body.weight(.semibold))
                .frame(width: 22, height: 22)
                .padding(4)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel("Audio & subtitles")
    }

    /// Size and colour pickers plus Background / Outline toggles; applies at once and saves to
    /// the synced preferences (the tvOS "Subtitle style" submenu).
    private var subtitleStyleMenu: some View {
        PlayerSubtitleStyleMenu(current: subtitleStyle, onSelect: selectSubtitleStyle)
    }

    private func menuPresenceChanged(_ isOpen: Bool) {
        isMenuOpen = isOpen
        if isOpen {
            hudHideTask?.cancel()
        } else {
            scheduleHUDAutoHide()
        }
    }

    private func selectSubtitleStyle(_ style: SubtitleStyle) {
        pickedSubtitleStyle = style
        scheduleHUDAutoHide()
        Task { await session.saveSubtitleStyle(style) }
    }

    private var qualityMenu: some View {
        Menu {
            Group {
                Section("Quality") {
                    ForEach(PlayerQualityPreset.all, id: \.title) { preset in
                        checkButton(preset.title, isOn: selectedMaxBitrate == preset.bitrate) {
                            changeQuality(preset.bitrate)
                        }
                    }
                }
            }
            .onPlayerMenuPresence(menuPresenceChanged)
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.body.weight(.semibold))
                .frame(width: 22, height: 22)
                .padding(4)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel("Quality")
    }

    private func checkButton(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        PlayerCheckButton(title: title, isOn: isOn) {
            action()
            scheduleHUDAutoHide()
        }
    }

    private var transportControls: some View {
        GlassEffectContainer(spacing: 28) {
            HStack(spacing: 28) {
                transportButton("gobackward.10", size: 24, label: "Back 10 seconds") { skip(by: -10) }
                transportButton(isPlaying ? "pause.fill" : "play.fill", size: 34, label: isPlaying ? "Pause" : "Play") {
                    togglePlayPause()
                }
                transportButton("goforward.10", size: 24, label: "Forward 10 seconds") { skip(by: 10) }
            }
        }
        .opacity(scrubTarget == nil ? 1 : 0)
    }

    private func transportButton(_ systemImage: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            scheduleHUDAutoHide()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size * 1.5, height: size * 1.5)
                .padding(8)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            PlayerScrubber(
                currentTime: displayTime,
                playbackTime: currentTime,
                bufferedTime: clock.bufferedTime,
                duration: effectiveDuration,
                chapters: resolvedChapters,
                trickplay: trickplay,
                scrubTarget: $scrubTarget,
                onScrubStart: { hudHideTask?.cancel() },
                onCommit: { target in
                    commitScrub(to: target)
                }
            )

            HStack {
                Text(DetailFormatting.timecode(ms: Int64(max(0, displayTime) * 1000.0)))
                Spacer()
                Text("-" + DetailFormatting.timecode(ms: Int64(max(0, effectiveDuration - displayTime) * 1000.0)))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.8))
            .luneTabular()
        }
    }

    // MARK: - Skip Pill & Up Next

    private func skipPill(_ segment: SkipSegment) -> some View {
        PlayerSkipPill(
            label: skipPillLabel,
            isCountingDown: skipState.countdownRemaining != nil,
            bottomPadding: isHUDVisible ? 84 : 28,
            onSkip: { performSkip(segment) },
            onKeepWatching: cancelAutoSkip
        )
        .animation(.easeOut(duration: 0.2), value: isHUDVisible)
    }

    private func upNextOverlay(_ next: MediaItemSummaryDTO, phase: UpNextPhase) -> some View {
        PlayerUpNextOverlay(
            next: next,
            phase: phase,
            countdown: $upNextCountdown,
            isDismissed: { upNextDismissed },
            displayedSeconds: upNextDisplayedCountdown.seconds,
            countdownTotal: upNextDisplayedCountdown.total,
            onPlayNext: { Task { await playNextEpisode(next) } },
            onDismiss: { dismissUpNext(phase) }
        )
    }

    // MARK: - Status Overlays

    @ViewBuilder
    private var statusOverlay: some View {
        if stoppedByAdmin {
            errorCard(title: "Playback stopped", message: "The person who runs this server stopped it.", canRetry: false)
        } else if let endFailure {
            errorCard(
                title: endFailure.heading,
                message: endFailure.message(isAdmin: session.currentUser?.isAdmin == true),
                canRetry: true
            )
        } else if case .error(let message) = playerState {
            errorCard(title: "Couldn’t play this", message: message, canRetry: true)
        } else if playerState == .loading || isBuffering || failureProbe.isActive || isEngineStarting || playerState == .idle {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .allowsHitTesting(false)
        }
    }

    private func errorCard(title: String, message: String, canRetry: Bool) -> some View {
        PlayerErrorCard(
            title: title,
            message: message,
            onRetry: canRetry ? { retry() } : nil,
            onClose: close
        )
    }

    // MARK: - Actions

    private func togglePlayPause() {
        guard let engine else { return }
        if isPlaying {
            engine.pause()
            Task { await syncProgressNow() }
        } else {
            engine.play()
        }
    }

    /// Relative skip stacked on the pending target, so rapid taps keep advancing.
    private func skip(by delta: Double) {
        var target = max(0, (pendingSeekTarget ?? currentTime) + delta)
        if effectiveDuration > 0 { target = min(effectiveDuration, target) }
        pendingSeekTarget = target
        seekTask?.cancel()
        seekTask = Task {
            await seek(to: target)
            if pendingSeekTarget == target { pendingSeekTarget = nil }
        }
    }

    private func commitScrub(to target: Double) {
        scrubTarget = nil
        pendingSeekTarget = target
        seekTask?.cancel()
        seekTask = Task {
            await seek(to: target)
            if pendingSeekTarget == target { pendingSeekTarget = nil }
        }
        scheduleHUDAutoHide()
    }

    private func changeQuality(_ bitrate: Int64?) {
        guard bitrate != selectedMaxBitrate else { return }
        selectedMaxBitrate = bitrate
        load(from: loads.reload(
            activeItemID,
            positionSeconds: endFailure != nil ? watched.seconds : currentTime,
            audioStreamIndex: activeAudioTrackIndex,
            subtitle: activeSubtitleTrackIndex.map(AetherSubtitleStart.engineTrack) ?? .off
        ))
    }

    private func showHUDTemporarily() {
        guard !isUpNextVisible else { return }
        if showPauseSynopsis {
            dismissPauseSynopsis()
            return
        }
        withAnimation(.easeOut(duration: 0.2)) { isHUDVisible = true }
        scheduleHUDAutoHide()
    }

    private func scheduleHUDAutoHide() {
        hudHideTask?.cancel()
        pauseIdleGeneration &+= 1
        guard isPlaying, scrubTarget == nil else { return }
        hudHideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, isPlaying, scrubTarget == nil, !isMenuOpen, !showInfoSheet else { return }
            withAnimation(.easeOut(duration: 0.25)) { isHUDVisible = false }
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

    /// Any tap or drag on the synopsis: the controls come back and the countdown starts over.
    private func dismissPauseSynopsis() {
        guard showPauseSynopsis else { return }
        pauseIdleGeneration &+= 1
        withAnimation(LuneMotion.ui) {
            showPauseSynopsis = false
            isHUDVisible = true
        }
    }

    private func close() {
        closePlayer()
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
            guard playerState == .ended else { return }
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
            playbackEnded = true
        } else {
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
        playerState = .error(fallbackMessage)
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
                  playerState != .paused,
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
            if activeTitle == nil { activeTitle = loaded.title }
            engine?.setNowPlayingInfo(nowPlayingInfo(title: loaded.title, detail: loaded))
        }
    }

    private func retry() {
        load(from: loads.retry(activeItemID, positionSeconds: endFailure != nil ? watched.seconds : currentTime))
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
        router.dismissPlayback(afterSaving: teardownAndStop())
    }

    // MARK: - Playback Lifecycle

    private func startInitialPlayback() async {
        do {
            let shared = try AetherEngineHolder.shared.engine()
            engine = shared
            pip.attach(to: shared)
            pip.onRestore = { showHUDTemporarily() }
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
        streamOffsetSeconds = 0
        loads.reopen()

        await loadItem(
            itemID: request.itemID,
            startPositionMS: request.startPositionMs,
            preferredAudioStreamIndex: request.audioStreamIndex,
            subtitleStart: AetherSubtitleStart(requestID: request.subtitleID),
            maxBitrate: selectedMaxBitrate
        )
    }

    private func loadItem(
        itemID: String,
        startPositionMS: Int64?,
        preferredAudioStreamIndex: Int?,
        subtitleStart: AetherSubtitleStart,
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
        didFinish = false
        startupCheckTask?.cancel()
        startupCheckTask = nil
        detailTask?.cancel()
        progressSyncTask?.cancel()
        seekTask?.cancel()
        pendingSeekTarget = nil
        scrubTarget = nil
        playerState = .loading

        let fetchTask = Task { [client = session.client] in
            try? await client.itemDetail(id: itemID)
        }
        detailTask = fetchTask

        // A saved limit only converts titles above it (or whose bitrate isn't known).
        let sourceBitrate = maxBitrate == nil ? nil : await fetchTask.value?.bitrate
        let capabilities = await AppleTVCapabilities.probeForAether(
            maxBitrate: maxBitrate,
            startPositionMS: startPositionMS,
            forceTranscode: QualityLimit.needsConversion(limit: maxBitrate, sourceBitrate: sourceBitrate) ? true : nil,
            clientName: LuneDevice.clientName
        )

        var negotiatedPlan: PlaybackPlan?
        do {
            let clockPlan = try await session.client.negotiateOnTitleClock(itemID: itemID, capabilities: capabilities)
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

            let resumeSeconds = clockPlan.startSeconds(requestedStartMS: startPositionMS)
            let engineStartSeconds = clockPlan.engineStartPosition(requestedStartMS: startPositionMS)

            // Lune's sidecar subtitles appear alongside the embedded tracks.
            var externalSubtitles: [ExternalSubtitleTrack] = []
            var sidecarPositions: [Int: Int] = [:]
            for subtitle in negotiated.subtitles where subtitle.source == "sidecar" {
                if let url = await session.client.resolveURL(subtitle.url) {
                    sidecarPositions[subtitle.index] = externalSubtitles.count
                    externalSubtitles.append(
                        ExternalSubtitleTrack(
                            url: url,
                            name: subtitle.label.isEmpty ? DetailFormatting.languageDisplayName(subtitle.language) : subtitle.label,
                            language: subtitle.language,
                            isForced: subtitle.forced == true,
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
            options.externalSubtitles = externalSubtitles
            // Start on the tracks the server picked from the user's preferences (it applies the
            // anime Sub/Dub choice to anime only), unless the viewer chose one explicitly.
            options.initialSubtitleTrackID = subtitleStart.initialTrackID(plan: negotiated, sidecarPositions: sidecarPositions)

            engine.setNowPlayingInfo(nowPlayingInfo(title: activeTitle, detail: itemDetail))

            guard loads.isCurrent(token) else {
                abandon(negotiated)
                return
            }
            // Seed watched and the stream offset right before `engine.load` so ticks from the
            // outgoing stream keep its offset until handoff, and an immediate end or failure at
            // the resume point asks the server about that position rather than 0:00.
            streamOffsetSeconds = clockPlan.streamOffsetSeconds
            watched = WatchedPosition(startSeconds: resumeSeconds ?? streamOffsetSeconds)
            loads.willLoad()
            try await engine.load(
                url: streamURL,
                startPosition: engineStartSeconds,
                options: options,
                audioSourceStreamIndex: audioStream.map(Int32.init)
            )

            guard loads.isCurrent(token) else {
                // Closed while the engine was starting: silence it, unless another player has it now.
                if loads.isClosed, loads.ownsEngine { engine.stop(resetDisplayCriteria: true) }
                return
            }
            pip.refresh()
            loads.didLoad(itemID)
            if endFailure == nil, !didFinish, !stoppedByAdmin, !failureProbe.isActive {
                if engine.state == .ended {
                    await handleEnded()
                } else if case .error(let message) = engine.state {
                    await handlePlaybackError(message, plan: negotiated, token: token, itemID: itemID)
                } else {
                    startPeriodicProgressSync()
                    prefetchNextEpisode(itemID: itemID)
                    showHUDTemporarily()
                    scheduleStartupStallCheck(token: token, itemID: itemID, plan: negotiated, startSeconds: resumeSeconds ?? 0)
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

    /// Lock screen / Control Center identity. The engine fills in elapsed time, rate and duration.
    private func nowPlayingInfo(title: String?, detail: MediaItemDetailDTO?) -> [String: Any] {
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = detail?.title ?? title ?? ""
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
        if let detail, detail.kind == "episode", let seriesTitle = detail.seriesTitle {
            info[MPMediaItemPropertyArtist] = seriesTitle
            if let code = DetailFormatting.episodeCode(
                season: detail.seasonNumber,
                episode: detail.episodeNumber,
                absolute: detail.absoluteEpisodeNumber
            ) {
                info[MPMediaItemPropertyAlbumTitle] = code
            }
        } else if let year = detail?.year, year > 0 {
            info[MPMediaItemPropertyArtist] = String(year)
        }
        return info
    }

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
            performSkip(segment)
        }
    }

    /// Seeks past `segment`; credits that run to the end play the next episode instead.
    private func performSkip(_ segment: SkipSegment) {
        skipTracker.markHandled(segment)
        let endsPlayback = segment.isCredits && segment.reachesEnd(durationMS: Int64(effectiveDuration * 1000.0))
        updateSkipState()
        if endsPlayback, let next = nextEpisode, !upNextDismissed {
            Task { await playNextEpisode(next) }
            return
        }
        var target = Double(segment.endMS) / 1000.0
        if effectiveDuration > 1 { target = min(target, effectiveDuration - 0.5) }
        Task { await seek(to: target) }
    }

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
                subtitle: activeSubtitleTrackIndex.map(AetherSubtitleStart.engineTrack) ?? .off
            ))
            return
        }
        await engine.seek(to: seconds)
        await syncProgressNow()
    }

    /// Watch Credits puts the episode back full screen; after the end of the file it closes.
    private func dismissUpNext(_ phase: UpNextPhase) {
        upNextDismissed = true
        upNextCountdown = nil
        cancelAutoSkip()
        if phase == .ended { close() }
    }

    private func playNextEpisode(_ next: MediaItemSummaryDTO) async {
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

        await loadItem(
            itemID: next.id,
            startPositionMS: 0,
            preferredAudioStreamIndex: nil,
            subtitleStart: .serverDefault,
            maxBitrate: selectedMaxBitrate
        )
    }

    /// Stops playback and saves where it got to. The task ends once that is saved; nil when the
    /// player had already been closed.
    @discardableResult
    private func teardownAndStop() -> Task<Void, Never>? {
        guard loads.close() else { return nil }
        startupCheckTask?.cancel()
        startupCheckTask = nil
        detailTask?.cancel()
        detailTask = nil
        hudHideTask?.cancel()
        progressSyncTask?.cancel()
        seekTask?.cancel()

        let sessionIDToStop = plan?.sessionID
        let itemIDToSync = activeItemID
        // Nothing to save while the clock still belongs to the title before, or once a broken-off
        // stream has saved its own position.
        let isSavable = loads.hasLoaded(activeItemID) && endFailure == nil
        let finalPositionMS = isSavable ? Int64(max(0, currentTime) * 1000.0) : 0
        let isCompleted = didFinish || failureProbe.countsAsCompletedOnClose
            || (effectiveDuration > 0 && (currentTime / effectiveDuration) >= StreamEnding.watchedFraction)
        let client = session.client

        pip.detach()
        engine?.stop(resetDisplayCriteria: true)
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
        let positionMS = Int64(max(0, currentTime) * 1000.0)
        if !forceCompleted && abs(positionMS - lastSyncedPositionMS) < 1000 { return }
        lastSyncedPositionMS = positionMS
        do {
            let progress = try await session.client.updateProgress(
                itemID: activeItemID,
                positionMS: positionMS,
                completed: forceCompleted ? true : nil,
                sessionID: sessionID
            )
            if progress.sessionStopped == true {
                engine?.stop(resetDisplayCriteria: true)
                stoppedByAdmin = true
            }
        } catch {
            // Keep playback uninterrupted on transient sync errors.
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

// MARK: - Scrubber

/// Draggable timeline with buffered range, chapter ticks and a trickplay thumbnail above the
/// thumb while dragging. Playback keeps running until the drag ends, then seeks once.
private struct PlayerScrubber: View {
    let currentTime: Double
    let playbackTime: Double
    let bufferedTime: Double
    let duration: Double
    let chapters: [LuneKit.ChapterInfo]
    let trickplay: TrickplayPreviewStore
    @Binding var scrubTarget: Double?
    let onScrubStart: () -> Void
    let onCommit: (Double) -> Void

    private let previewWidth: CGFloat = 176

    var body: some View {
        let total = max(1, duration)
        let progress = min(max(currentTime / total, 0), 1)
        let buffered = min(max(bufferedTime / total, 0), 1)
        let isScrubbing = scrubTarget != nil
        let barHeight: CGFloat = isScrubbing ? 10 : 6

        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22))
                Capsule().fill(Color.white.opacity(0.32))
                    .frame(width: geo.size.width * buffered)
                Capsule().fill(Color.white)
                    .frame(width: geo.size.width * progress)

                ForEach(chapters) { chapter in
                    let fraction = min(max((Double(chapter.startMS) / 1000.0) / total, 0), 1)
                    if fraction > 0.01 && fraction < 0.99 {
                        Rectangle()
                            .fill(Color.black.opacity(0.6))
                            .frame(width: 2)
                            .offset(x: geo.size.width * fraction)
                    }
                }
            }
            .frame(height: barHeight)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                Circle()
                    .fill(Color.white)
                    .frame(width: isScrubbing ? 22 : 14, height: isScrubbing ? 22 : 14)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    .offset(x: geo.size.width * progress - (isScrubbing ? 11 : 7))
            }
            .overlay(alignment: .bottomLeading) {
                if let scrubTarget {
                    let x = min(max(geo.size.width * progress - previewWidth / 2, 0), max(0, geo.size.width - previewWidth))
                    ScrubPreview(
                        image: trickplay.tile(atSeconds: scrubTarget),
                        aspectRatio: trickplay.aspectRatio,
                        hasTrickplay: trickplay.info != nil,
                        targetTime: scrubTarget,
                        width: previewWidth
                    )
                    .offset(x: x, y: -(geo.size.height + 8))
                    .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard duration > 0 else { return }
                        if scrubTarget == nil { onScrubStart() }
                        let fraction = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                        scrubTarget = fraction * duration
                    }
                    .onEnded { _ in
                        guard let target = scrubTarget else { return }
                        onCommit(target)
                    }
            )
            .animation(.easeOut(duration: 0.15), value: isScrubbing)
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(DetailFormatting.timecode(ms: Int64(max(0, playbackTime) * 1000.0)))
        .accessibilityAdjustableAction { direction in
            let delta: Double = direction == .increment ? 10 : -10
            onCommit(min(max(0, playbackTime + delta), max(duration, 0)))
        }
    }
}

private struct ScrubPreview: View {
    let image: CGImage?
    let aspectRatio: CGFloat
    let hasTrickplay: Bool
    let targetTime: Double
    let width: CGFloat

    var body: some View {
        VStack(spacing: 6) {
            if hasTrickplay {
                ZStack {
                    Color.black
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                }
                .frame(width: width, height: width / max(aspectRatio, 0.1))
                .clipShape(RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: LuneRadius.sm, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                )
            }
            Text(DetailFormatting.timecode(ms: Int64(max(0, targetTime) * 1000.0)))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .luneTabular()
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(LuneColor.scrimInk.opacity(0.6), in: Capsule())
        }
        .frame(width: width)
        .allowsHitTesting(false)
    }
}
