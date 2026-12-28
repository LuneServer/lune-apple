import AVFoundation
import Foundation
import Observation

@Observable
@MainActor
public final class PlaybackController {
    public enum Status: Sendable, Equatable {
        case idle
        case loading
        case playing
        case paused
        case buffering
        case ended
        case stoppedByAdmin
        case failed(String)

        /// A card says why the video stopped.
        public var isStoppedForGood: Bool {
            switch self {
            case .stoppedByAdmin, .failed: true
            default: false
            }
        }
    }

    public let player: AVPlayer
    public private(set) var status: Status = .idle
    public private(set) var itemID: String?
    public private(set) var plan: PlaybackPlan?
    public private(set) var streamOffsetSec: TimeInterval = 0
    public private(set) var currentTimeSec: TimeInterval = 0
    public private(set) var durationSec: TimeInterval = 0
    public private(set) var activeChapter: ChapterInfo?
    /// Skip button / auto-skip countdown state for the playhead (see `SkipSegmentTracker`).
    public private(set) var skipState: SkipState = .none
    /// Set by the view from the user's preferences, the item kind and Up Next availability.
    public var autoSkipPolicy = AutoSkipPolicy()
    public private(set) var activeSubtitleCues: [WebVTTCue] = []
    public private(set) var selectedAudioIndex: Int?
    public private(set) var selectedSubtitleIndex: Int?
    public private(set) var burnSubtitleStreamIndex: Int?
    public private(set) var nextEpisode: MediaItemSummaryDTO?
    /// The closing credits are playing (`UpNextTiming`), so the Up Next screen can take over.
    public private(set) var isInClosingCredits: Bool = false
    public private(set) var presentationSize: CGSize?
    public var subtitleSyncOffsetSec: TimeInterval = 0

    private let client: LuneClient
    private var subtitleCues: [WebVTTCue] = []
    private var subtitleCueIDs: Set<String> = []
    private var loadedSubtitleTrack: SubtitleStreamDTO?
    private var loadedSubtitleStartOffsetSec: TimeInterval = 0
    private var didFallbackToTranscode = false
    private var maxBitrate: Int64?

    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var progressSyncTask: Task<Void, Never>?
    private var subtitleLoadTask: Task<Void, Never>?
    private var nextEpisodeTask: Task<Void, Never>?
    private var lastSyncedPositionMS: Int64 = -1
    private var skipTracker = SkipSegmentTracker()
    /// Bumped by every `load` and `stop`: a load that isn't the newest any more must not start playing.
    private var generation = 0
    /// What the last `load` was asked for, for `retry()`.
    private var lastLoad: LoadRequest?
    /// Whether `currentTimeSec` belongs to the current title yet.
    private var hasAttached = false
    private var watched = WatchedPosition()
    private var failureProbe: StreamFailureProbe = .none
    private var didFinish = false
    /// The stream broke off and its position is already saved.
    private var brokeOff = false
    /// Set by the view: admins get told where to look when a file is damaged.
    public var isAdmin = false
    /// Optional async lookup used if a stream fails before `noteOpened(alreadyWatched:)` ran.
    public var resolveAlreadyWatched: (@MainActor (String) async -> Bool?)?
    /// Whether the title was already watched when it was opened. nil until the view knows.
    private var wasWatched: Bool?

    private struct LoadRequest {
        let itemID: String
        let startPositionMS: Int64?
        let audioStreamIndex: Int?
        let subtitleIndex: Int?
        let burnSubtitleStreamIndex: Int?
        let maxBitrate: Int64?
    }

    public init(client: LuneClient, player: AVPlayer = AVPlayer()) {
        self.client = client
        self.player = player
    }

    /// Negotiates playback for `itemID` and starts streaming via `AVPlayer`.
    public func load(
        itemID: String,
        startPositionMS: Int64? = nil,
        audioStreamIndex: Int? = nil,
        subtitleIndex: Int? = nil,
        burnSubtitleStreamIndex: Int? = nil,
        maxBitrate: Int64? = nil,
        forceTranscode: Bool = false
    ) async {
        // Moving on to the prefetched next episode means the outgoing one is finished: save it
        // as watched, so the watched count and Next Up move on (otherwise it keeps the last
        // periodic sync, often ~80% from the credits, and reads as unwatched).
        let isAdvancingToNextEpisode = self.itemID != nil && self.nextEpisode?.id == itemID
        generation += 1
        let generation = generation
        lastLoad = LoadRequest(
            itemID: itemID,
            startPositionMS: startPositionMS,
            audioStreamIndex: audioStreamIndex,
            subtitleIndex: subtitleIndex,
            burnSubtitleStreamIndex: burnSubtitleStreamIndex,
            maxBitrate: maxBitrate
        )
        await stopInternal(
            syncFinalProgress: self.itemID != nil && self.itemID != itemID,
            markCompleted: isAdvancingToNextEpisode
        )

        guard generation == self.generation else { return }
        if self.itemID != itemID {
            // Nothing of the title before may be saved, or started from, on this one.
            currentTimeSec = Double(max(0, startPositionMS ?? 0)) / 1000.0
            durationSec = 0
            wasWatched = nil
        }
        hasAttached = false
        didFinish = false
        failureProbe = .none
        brokeOff = false
        self.itemID = itemID
        self.maxBitrate = maxBitrate
        self.didFallbackToTranscode = forceTranscode
        self.status = .loading
        self.nextEpisode = nil
        self.isInClosingCredits = false
        self.presentationSize = nil

        let requestedStartMS: Int64? = forceTranscode ? 0 : startPositionMS
        let caps = await AppleTVCapabilities.probe(
            maxBitrate: maxBitrate,
            audioStreamIndex: audioStreamIndex,
            burnSubtitleStreamIndex: burnSubtitleStreamIndex,
            startPositionMS: requestedStartMS,
            forceTranscode: forceTranscode ? true : nil
        )

        do {
            guard generation == self.generation else { return }
            let negotiated = try await client.negotiatePlayback(itemID: itemID, capabilities: caps)
            guard generation == self.generation else {
                // The player closed or moved on while the server got this ready.
                Task.detached { [client] in try? await client.stopPlaybackSession(sessionID: negotiated.sessionID) }
                return
            }
            let desiredSeekMS: Int64? = (forceTranscode && (startPositionMS ?? 0) > 0) ? startPositionMS : nil
            try await attachPlan(negotiated, preferredSubtitleIndex: subtitleIndex, overrideSeekMS: desiredSeekMS)
            prefetchNextEpisode(itemID: itemID)
        } catch where error.isCancellation || generation != self.generation {
            // A cancelled request is not a playback failure (the load was superseded or abandoned).
            return
        } catch {
            self.status = .failed(error.plainMessage ?? PlainMessages.somethingWrong)
        }
    }

    /// Starts the current title again after a failure: from where it had got to, or the way it was
    /// first asked for when it never started.
    public func retry() async {
        guard let last = lastLoad else { return }
        let position = brokeOff ? watched.seconds : currentTimeSec
        await load(
            itemID: last.itemID,
            startPositionMS: hasAttached && position > 1 ? Int64(position * 1000.0) : last.startPositionMS,
            audioStreamIndex: hasAttached ? selectedAudioIndex : last.audioStreamIndex,
            subtitleIndex: hasAttached ? selectedSubtitleIndex : last.subtitleIndex,
            burnSubtitleStreamIndex: hasAttached ? burnSubtitleStreamIndex : last.burnSubtitleStreamIndex,
            maxBitrate: last.maxBitrate
        )
    }

    public func togglePlayPause() {
        if player.timeControlStatus == .playing {
            pause()
        } else {
            play()
        }
    }

    /// The title's details have loaded. Only the first answer counts: playing a watched title again
    /// clears its mark on the server, so a later load (another quality, Retry) can't tell any more.
    public func noteOpened(alreadyWatched: Bool) {
        if wasWatched == nil { wasWatched = alreadyWatched }
    }

    public func play() {
        didFinish = false
        player.play()
        status = .playing
    }

    public func pause() {
        player.pause()
        status = .paused
        Task { await syncProgressNow() }
    }

    /// Seeks to an absolute media timestamp in seconds.
    /// For HLS (`remux`/`transcode`), seeks locally if within the current stream window or renegotiates if outside.
    public func seek(toAbsoluteSeconds targetSec: TimeInterval) async {
        guard let plan, let itemID else { return }
        let clamped = max(0, min(durationSec > 0 ? durationSec : targetSec, targetSec))
        watched.seek(to: clamped)

        if plan.mode == "direct" {
            let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
            await player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
            updateTimelineState(absoluteSeconds: clamped)
            reloadEmbeddedSubtitleIfNeeded(forAbsoluteSeconds: clamped)
            await syncProgressNow()
            return
        }

        // HLS remux / transcode: check if target is within currently loaded range.
        let localTarget = clamped - streamOffsetSec
        if localTarget >= 0, isTimeWithinSeekableRange(localTarget) {
            let cmTime = CMTime(seconds: localTarget, preferredTimescale: 600)
            await player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
            updateTimelineState(absoluteSeconds: clamped)
            reloadEmbeddedSubtitleIfNeeded(forAbsoluteSeconds: clamped)
            await syncProgressNow()
            return
        }

        // Outside current HLS window: stop old session and renegotiate at `targetSec`.
        let oldSessionID = plan.sessionID
        let currentAudio = selectedAudioIndex
        let currentSub = selectedSubtitleIndex
        let currentBurn = burnSubtitleStreamIndex
        Task.detached { [client] in
            try? await client.stopPlaybackSession(sessionID: oldSessionID)
        }

        await load(
            itemID: itemID,
            startPositionMS: Int64(clamped * 1000.0),
            audioStreamIndex: currentAudio,
            subtitleIndex: currentSub,
            burnSubtitleStreamIndex: currentBurn,
            maxBitrate: maxBitrate,
            forceTranscode: didFallbackToTranscode
        )
    }

    /// Called by `AVPlayerViewControllerDelegate` when the user scrubs via the Siri Remote
    /// so timeline state, chapters, and embedded subtitles stay synchronized immediately.
    public func handleUserScrub(toLocalSeconds localSeconds: TimeInterval) {
        guard localSeconds.isFinite && localSeconds >= 0 else { return }
        let absoluteSec = streamOffsetSec + localSeconds
        watched.seek(to: absoluteSec)
        updateTimelineState(absoluteSeconds: absoluteSec)
        reloadEmbeddedSubtitleIfNeeded(forAbsoluteSeconds: absoluteSec)
        Task { await syncProgressNow() }
    }

    /// Skips `segment` by seeking to its end. Segments that run to the end of the media
    /// (`SkipState.endsPlayback`) are the view's to handle: it plays the next episode or finishes.
    public func skip(_ segment: SkipSegment) async {
        skipTracker.markHandled(segment)
        refreshSkipState()
        var targetSec = Double(segment.endMS) / 1000.0
        if durationSec > 1 { targetSec = min(targetSec, durationSec - 0.5) }
        await seek(toAbsoluteSeconds: targetSec)
    }

    /// Cancels a running auto-skip countdown ("Watch Intro"), leaving only the Skip button.
    public func cancelAutoSkip() {
        guard let segment = skipState.segment else { return }
        skipTracker.markHandled(segment)
        refreshSkipState()
    }

    /// Marks a segment handled without seeking (the view advanced to the next episode instead).
    public func markSkipHandled(_ segment: SkipSegment) {
        skipTracker.markHandled(segment)
        refreshSkipState()
    }

    private func refreshSkipState() {
        let state = skipTracker.update(
            positionMS: Int64(currentTimeSec * 1000.0),
            durationMS: Int64(durationSec * 1000.0),
            policy: autoSkipPolicy
        )
        if state != skipState { skipState = state }
        if state.shouldSkipNow, let segment = state.segment, !state.endsPlayback {
            skipTracker.markHandled(segment)
            Task { await skip(segment) }
        }
    }

    /// Switches audio track by renegotiating from the current absolute position.
    public func selectAudioTrack(index: Int) async {
        guard let itemID else { return }
        let posMS = Int64(currentTimeSec * 1000.0)
        await load(
            itemID: itemID,
            startPositionMS: posMS,
            audioStreamIndex: index,
            subtitleIndex: selectedSubtitleIndex,
            burnSubtitleStreamIndex: burnSubtitleStreamIndex,
            maxBitrate: maxBitrate,
            forceTranscode: didFallbackToTranscode
        )
    }

    /// Selects a subtitle track (or `nil` to disable subtitles).
    /// Text tracks load WebVTT asynchronously; bitmap burn-in tracks trigger server renegotiation.
    public func selectSubtitle(index: Int?) async {
        guard let plan, let itemID else { return }
        subtitleLoadTask?.cancel()

        guard let index, let track = plan.subtitles.first(where: { $0.index == index }) else {
            selectedSubtitleIndex = nil
            clearSubtitleState()
            if burnSubtitleStreamIndex != nil {
                // Renegotiate without burn-in.
                let posMS = Int64(currentTimeSec * 1000.0)
                await load(
                    itemID: itemID,
                    startPositionMS: posMS,
                    audioStreamIndex: selectedAudioIndex,
                    subtitleIndex: nil,
                    burnSubtitleStreamIndex: nil,
                    maxBitrate: maxBitrate,
                    forceTranscode: didFallbackToTranscode
                )
            }
            return
        }

        if track.requiresBurnIn == true {
            clearSubtitleState()
            let posMS = Int64(currentTimeSec * 1000.0)
            await load(
                itemID: itemID,
                startPositionMS: posMS,
                audioStreamIndex: selectedAudioIndex,
                subtitleIndex: index,
                burnSubtitleStreamIndex: track.streamIndex,
                maxBitrate: maxBitrate,
                forceTranscode: didFallbackToTranscode
            )
            return
        }

        if burnSubtitleStreamIndex != nil {
            // Switching from bitmap burn-in to a text track: renegotiate to clear server burn-in,
            // and `attachPlan` will load the newly selected text subtitle track.
            clearSubtitleState()
            let posMS = Int64(currentTimeSec * 1000.0)
            await load(
                itemID: itemID,
                startPositionMS: posMS,
                audioStreamIndex: selectedAudioIndex,
                subtitleIndex: index,
                burnSubtitleStreamIndex: nil,
                maxBitrate: maxBitrate,
                forceTranscode: didFallbackToTranscode
            )
            return
        }

        selectedSubtitleIndex = index
        clearSubtitleState()
        loadTextSubtitle(track: track, startOffsetSec: Int(max(0, currentTimeSec)))
    }

    /// Stops playback, sends final watch progress, and fires `DELETE /api/v1/playback/sessions/{id}`
    /// in a detached task so server FFmpeg workers terminate immediately even if the caller's task is cancelled.
    /// The returned task ends once the position is saved; nil when there was nothing to stop.
    @discardableResult
    public func stop() -> Task<Void, Never>? {
        generation += 1
        let sessionIDToStop = plan?.sessionID
        let itemIDToSync = itemID
        let finalPositionMS = hasAttached && !brokeOff ? Int64(currentTimeSec * 1000.0) : 0
        let isCompleted = didFinish || failureProbe.countsAsCompletedOnClose
            || (durationSec > 0 && (currentTimeSec / durationSec) >= StreamEnding.watchedFraction)
        failureProbe = .none
        lastLoad = nil

        teardownObserversAndPlayer()
        status = .idle
        plan = nil
        itemID = nil
        clearSubtitleState()
        activeChapter = nil
        skipState = .none

        guard sessionIDToStop != nil || itemIDToSync != nil else { return nil }
        return Task.detached { [client] in
            if let itemIDToSync, finalPositionMS > 0 {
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

    // MARK: - Private Playback Wiring

    private func stopInternal(syncFinalProgress: Bool, markCompleted: Bool = false) async {
        let sessionIDToStop = plan?.sessionID
        let itemIDToSync = itemID
        let finalPositionMS = hasAttached && !brokeOff ? Int64(currentTimeSec * 1000.0) : 0

        teardownObserversAndPlayer()
        plan = nil
        clearSubtitleState()
        activeChapter = nil
        skipState = .none

        if syncFinalProgress, let itemIDToSync, finalPositionMS > 0 {
            _ = try? await client.updateProgress(
                itemID: itemIDToSync,
                positionMS: finalPositionMS,
                completed: markCompleted ? true : nil,
                sessionID: sessionIDToStop
            )
        }
        if let sessionIDToStop {
            Task.detached { [client] in
                try? await client.stopPlaybackSession(sessionID: sessionIDToStop)
            }
        }
    }

    private func teardownObserversAndPlayer() {
        progressSyncTask?.cancel()
        progressSyncTask = nil
        subtitleLoadTask?.cancel()
        subtitleLoadTask = nil
        nextEpisodeTask?.cancel()
        nextEpisodeTask = nil

        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func attachPlan(
        _ plan: PlaybackPlan,
        preferredSubtitleIndex: Int?,
        overrideSeekMS: Int64? = nil
    ) async throws {
        let generation = generation
        guard let streamURL = await client.resolveURL(plan.streamURL) else {
            throw LuneAPIError.invalidServerURL(plan.streamURL)
        }
        guard generation == self.generation else {
            Task.detached { [client] in try? await client.stopPlaybackSession(sessionID: plan.sessionID) }
            throw CancellationError()
        }

        let effectiveResumeMS = overrideSeekMS ?? plan.resumePositionMS
        let seeksWithinFullTimeline = plan.mode == "direct" || plan.resumePositionMS == 0

        self.plan = plan
        skipTracker.reset(segments: plan.segments)
        skipState = .none
        self.durationSec = Double(plan.durationMS) / 1000.0
        self.streamOffsetSec = seeksWithinFullTimeline ? 0 : Double(plan.resumePositionMS) / 1000.0
        self.currentTimeSec = Double(effectiveResumeMS) / 1000.0
        self.watched = WatchedPosition(startSeconds: currentTimeSec)
        self.hasAttached = true
        self.selectedAudioIndex = plan.selectedAudioIndex
        self.burnSubtitleStreamIndex = plan.burnSubtitleStreamIndex

        let chosenSubIndex = preferredSubtitleIndex ?? plan.selectedSubtitleIndex
        self.selectedSubtitleIndex = chosenSubIndex
        if let chosenSubIndex,
           let track = plan.subtitles.first(where: { $0.index == chosenSubIndex }),
           track.requiresBurnIn != true {
            loadTextSubtitle(track: track, startOffsetSec: Int(max(0, self.currentTimeSec)))
        }

        let asset = AVURLAsset(url: streamURL)
        let playerItem = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: playerItem)

        let resumeSec = Double(effectiveResumeMS) / 1000.0
        let hlsOffsetSec = Double(plan.resumePositionMS) / 1000.0

        statusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            let itemStatus = item.status
            let errorDesc = item.error?.localizedDescription
            let itemPresentationSize = item.presentationSize
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch itemStatus {
                case .readyToPlay:
                    if itemPresentationSize.width > 0 && itemPresentationSize.height > 0 {
                        self.presentationSize = itemPresentationSize
                    }

                    // Direct Play and full-duration VOD transcode playlists start at 0:00 of the media,
                    // so AVPlayer seeks directly to `resumeSec` and displays the true position on the scrubber.
                    // Pre-seeked HLS streams (`-ss hlsOffsetSec`) start local time 0:00 at `hlsOffsetSec`.
                    if seeksWithinFullTimeline {
                        self.streamOffsetSec = 0
                        if resumeSec > 1 {
                            let target = CMTime(seconds: resumeSec, preferredTimescale: 600)
                            await self.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                        }
                    } else {
                        self.streamOffsetSec = hlsOffsetSec
                    }

                    self.player.play()
                    self.status = .playing
                case .failed:
                    await self.handlePlayerItemFailure(message: errorDesc ?? "Playback failed.")
                case .unknown:
                    self.status = .buffering
                @unknown default:
                    break
                }
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            let controlStatus = observedPlayer.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch self.status {
                case .idle, .loading, .ended, .stoppedByAdmin, .failed:
                    return
                case .playing, .paused, .buffering:
                    switch controlStatus {
                    case .playing:
                        self.status = .playing
                    case .paused:
                        self.status = .paused
                    case .waitingToPlayAtSpecifiedRate:
                        self.status = .buffering
                    @unknown default:
                        break
                    }
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.handleReachedEnd()
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            guard seconds.isFinite && seconds >= 0 else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let absSec = self.streamOffsetSec + seconds
                if self.status == .playing { self.watched.note(absSec, rate: Double(self.player.rate)) }
                self.updateTimelineState(absoluteSeconds: absSec)
            }
        }

        startPeriodicProgressSync()
    }

    /// The stream has nothing more. That is the end of the film unless the server proves otherwise:
    /// no answer, "not sure" and an older server all mean it has ended.
    private func handleReachedEnd() async {
        if let plan, let itemID, StreamEnding.isEarly(positionSeconds: watched.seconds, statedDurationMS: plan.durationMS) {
            let generation = generation
            failureProbe = .ended
            status = .buffering
            let endedAt = watched.seconds
            let failure = await client.streamFailure(
                streamPath: plan.streamURL,
                positionMS: StreamEnding.probePositionMS(seconds: watched.seconds)
            )
            // Closed or moved on meanwhile: that saved it as watched.
            guard generation == self.generation else { return }
            failureProbe = .none
            // Seeking back meanwhile carries on from there.
            guard watched.seconds == endedAt else {
                if status == .buffering { status = player.timeControlStatus == .paused ? .paused : .playing }
                return
            }
            if let failure {
                await recordStreamFailure(failure, plan: plan, itemID: itemID, generation: generation)
                return
            }
        }
        didFinish = true
        status = .ended
        await syncProgressNow(forceCompleted: true)
    }

    private func handlePlayerItemFailure(message: String) async {
        if let plan, let itemID {
            let generation = generation
            failureProbe = .error
            status = .buffering
            let failure = await client.streamFailure(
                streamPath: plan.streamURL,
                positionMS: StreamEnding.probePositionMS(seconds: watched.seconds)
            )
            guard generation == self.generation else { return }
            failureProbe = .none
            if let failure {
                await recordStreamFailure(failure, plan: plan, itemID: itemID, generation: generation)
                return
            }
        }
        if let plan, (plan.mode == "direct" || plan.mode == "remux"), !didFallbackToTranscode, let itemID {
            didFallbackToTranscode = true
            await load(
                itemID: itemID,
                startPositionMS: Int64(currentTimeSec * 1000.0),
                audioStreamIndex: selectedAudioIndex,
                subtitleIndex: selectedSubtitleIndex,
                burnSubtitleStreamIndex: burnSubtitleStreamIndex,
                maxBitrate: maxBitrate,
                forceTranscode: true
            )
            return
        }
        status = .failed(message)
    }

    private func recordStreamFailure(_ failure: StreamFailure, plan: PlaybackPlan, itemID: String, generation: Int) async {
        progressSyncTask?.cancel()
        brokeOff = true
        status = .failed(failure.message(isAdmin: isAdmin))
        if wasWatched == nil, let resolved = await resolveAlreadyWatched?(itemID) {
            guard generation == self.generation else { return }
            wasWatched = resolved
        }
        guard generation == self.generation else { return }
        let mark = StreamEnding.watchedMark(
            playedSeconds: watched.playedSeconds,
            durationSeconds: Double(plan.durationMS) / 1000.0,
            segments: plan.segments,
            wasWatched: wasWatched
        )
        _ = try? await client.updateProgress(
            itemID: itemID,
            positionMS: Int64(watched.seconds * 1000.0),
            completed: mark,
            sessionID: plan.sessionID
        )
    }

    private func updateTimelineState(absoluteSeconds: TimeInterval) {
        currentTimeSec = absoluteSeconds
        let currentMS = Int64(absoluteSeconds * 1000.0)

        if let chapters = plan?.chapters {
            activeChapter = chapters.first { currentMS >= $0.startMS && currentMS < $0.endMS && $0.isSkippable }
        } else {
            activeChapter = nil
        }

        if !subtitleCues.isEmpty {
            activeSubtitleCues = WebVTTParser.activeCues(in: subtitleCues, at: absoluteSeconds + subtitleSyncOffsetSec)
        } else if !activeSubtitleCues.isEmpty {
            activeSubtitleCues = []
        }

        refreshSkipState()

        let inCredits = nextEpisode != nil && UpNextTiming.phase(
            positionMS: Int64(absoluteSeconds * 1000.0),
            durationMS: Int64(durationSec * 1000.0),
            segments: plan?.segments ?? [],
            hasEnded: false
        ) == .credits
        if inCredits != isInClosingCredits { isInClosingCredits = inCredits }
    }

    private func isTimeWithinSeekableRange(_ localSec: TimeInterval) -> Bool {
        guard let ranges = player.currentItem?.seekableTimeRanges else { return false }
        for value in ranges {
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = (range.start + range.duration).seconds
            if start.isFinite && end.isFinite && localSec >= start && localSec <= end {
                return true
            }
        }
        return false
    }

    private func clearSubtitleState() {
        subtitleCues = []
        subtitleCueIDs = []
        activeSubtitleCues = []
        loadedSubtitleTrack = nil
        loadedSubtitleStartOffsetSec = 0
    }

    private func reloadEmbeddedSubtitleIfNeeded(forAbsoluteSeconds absoluteSec: TimeInterval) {
        guard let track = loadedSubtitleTrack,
              track.source == "embedded",
              selectedSubtitleIndex == track.index,
              loadedSubtitleStartOffsetSec > 0,
              absoluteSec < loadedSubtitleStartOffsetSec - 2.0 else {
            return
        }
        loadTextSubtitle(track: track, startOffsetSec: Int(max(0, absoluteSec)))
    }

    private func loadTextSubtitle(track: SubtitleStreamDTO, startOffsetSec: Int) {
        subtitleLoadTask?.cancel()
        let offsetSec: Int? = (track.source == "embedded" && startOffsetSec > 15) ? max(0, startOffsetSec - 10) : nil
        loadedSubtitleTrack = track
        loadedSubtitleStartOffsetSec = Double(offsetSec ?? 0)

        subtitleLoadTask = Task { [weak self, client] in
            var attempt = 0
            while attempt < 2 && !Task.isCancelled {
                attempt += 1
                var receivedAnyCue = false
                do {
                    let stream = try await client.streamSubtitleCues(path: track.url, startOffsetSec: offsetSec)
                    for try await batch in stream {
                        if Task.isCancelled { return }
                        receivedAnyCue = true
                        await MainActor.run {
                            guard let self, self.selectedSubtitleIndex == track.index else { return }
                            self.appendSubtitleCues(batch)
                        }
                    }
                    return
                } catch is CancellationError {
                    return
                } catch {
                    if receivedAnyCue || attempt >= 2 {
                        return
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    private func appendSubtitleCues(_ batch: [WebVTTCue]) {
        var added = false
        for cue in batch {
            if subtitleCueIDs.insert(cue.id).inserted {
                subtitleCues.append(cue)
                added = true
            }
        }
        guard added else { return }
        subtitleCues.sort { $0.startTime < $1.startTime }
        activeSubtitleCues = WebVTTParser.activeCues(
            in: subtitleCues,
            at: currentTimeSec + subtitleSyncOffsetSec
        )
    }

    private func prefetchNextEpisode(itemID: String) {
        nextEpisodeTask?.cancel()
        nextEpisodeTask = Task { [weak self, client] in
            if let next = try? await client.nextEpisode(itemID: itemID) {
                await MainActor.run {
                    guard let self, self.itemID == itemID else { return }
                    self.nextEpisode = next
                }
            }
        }
    }

    private func startPeriodicProgressSync() {
        progressSyncTask?.cancel()
        progressSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if Task.isCancelled { return }
                await self?.syncProgressNow()
            }
        }
    }

    /// Saves the current position now, e.g. when the app moves to the background.
    public func syncProgress() async {
        await syncProgressNow()
    }

    private func syncProgressNow(forceCompleted: Bool = false) async {
        guard let itemID, let sessionID = plan?.sessionID, !brokeOff else { return }
        let posMS = Int64(max(0, currentTimeSec) * 1000.0)
        if !forceCompleted && abs(posMS - lastSyncedPositionMS) < 1000 {
            return
        }
        lastSyncedPositionMS = posMS
        do {
            let progress = try await client.updateProgress(
                itemID: itemID,
                positionMS: posMS,
                completed: forceCompleted ? true : nil,
                sessionID: sessionID
            )
            if progress.sessionStopped == true {
                teardownObserversAndPlayer()
                status = .stoppedByAdmin
            }
        } catch {
            // Transient progress sync errors shouldn't interrupt active playback.
        }
    }
}
