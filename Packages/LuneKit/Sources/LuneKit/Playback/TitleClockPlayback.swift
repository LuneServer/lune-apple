import Foundation

/// Pure HLS playlist classifiers used to tell full-title VOD remuxes from growing EVENT fallbacks.
public enum HLSPlaylistProbe {
    /// True when the media playlist is seekable across its full length (VOD or already finished).
    public static func isVOD(_ body: String) -> Bool {
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "#EXT-X-PLAYLIST-TYPE:VOD" || line == "#EXT-X-ENDLIST" {
                return true
            }
        }
        return false
    }

    /// True when the playlist is a master (multivariant) playlist pointing to media playlists.
    public static func isMaster(_ body: String) -> Bool {
        body.split(whereSeparator: \.isNewline).contains {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("#EXT-X-STREAM-INF:")
        }
    }

    /// Returns the URI of the first variant declared in a master playlist, if any.
    public static func firstVariantURI(inMasterPlaylist body: String) -> String? {
        var expectURI = false
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                expectURI = true
                continue
            }
            if expectURI, !line.hasPrefix("#") {
                return line
            }
        }
        return nil
    }
}

/// Playback negotiation result for AetherEngine on the title's own clock.
public struct TitleClockPlan: Sendable, Equatable {
    /// The negotiated plan to pass to AetherEngine.
    public let plan: PlaybackPlan
    /// Where in the title to resume (ms), preserved from the first negotiation when a server HLS
    /// stream (`transcode` or VOD `remux`) was re-negotiated from 0:00.
    public let resumeMS: Int64
    /// Offset (seconds) to add to the engine's local clock to recover the true title position.
    /// Zero for Direct Play and full-title VOD HLS streams; non-zero only when the server fell
    /// back to a pre-seeked EVENT playlist or unknown-duration HLS stream.
    public let streamOffsetSeconds: Double

    public init(plan: PlaybackPlan, resumeMS: Int64, streamOffsetSeconds: Double = 0) {
        self.plan = plan
        self.resumeMS = resumeMS
        self.streamOffsetSeconds = max(0, streamOffsetSeconds)
    }

    /// Absolute media position in seconds where playback should start (for `WatchedPosition` and
    /// seeking). An explicit `requestedStartMS` wins over saved `resumeMS` (`0` starts over, `nil`
    /// resumes); under a second plays from the top.
    public func startSeconds(requestedStartMS: Int64?) -> Double? {
        if let explicit = requestedStartMS {
            return explicit > 1000 ? Double(explicit) / 1000.0 : nil
        }
        if resumeMS > 1000 {
            return Double(resumeMS) / 1000.0
        }
        return nil
    }

    /// The `startPosition` argument to hand to `AetherEngine.load`.
    /// Direct Play and full-title HLS streams (`streamOffsetSeconds == 0` and
    /// `plan.resumePositionMS == 0`) seek locally to `startSeconds`; a pre-seeked HLS stream
    /// already starts at `streamOffsetSeconds` and must not be seeked a second time.
    public func engineStartPosition(requestedStartMS: Int64?) -> Double? {
        if streamOffsetSeconds > 0 {
            return nil
        }
        if plan.mode != "direct", plan.resumePositionMS > 0 {
            return nil
        }
        return startSeconds(requestedStartMS: requestedStartMS)
    }
}

public extension LuneClient {
    /// Negotiates a stream for AetherEngine on the title's own clock, and says where in the title
    /// to start it.
    ///
    /// Server-generated HLS streams (`transcode` and `remux`) rebase timestamps to 0:00 where the
    /// server began streaming, so one begun at the resume point would show, and save, 0:00 there.
    /// Asking for it from the top (`startPositionMS = 0`) instead yields a full-title VOD playlist
    /// covering `0..duration`, so AetherEngine starts at the resume point on the title's own clock.
    ///
    /// For `remux`, the server falls back to a growing `EVENT` playlist (without on-demand segment
    /// seeking) whenever it cannot build a keyframe index. We inspect the `0:00` playlist first; if
    /// it is not VOD, we stop that session immediately and fall back to a pre-seeked `remux` with
    /// `streamOffsetSeconds` set so the player still resumes cleanly and displays/saves the true
    /// media position.
    func negotiateOnTitleClock(
        itemID: String,
        capabilities: ClientCapabilities
    ) async throws -> TitleClockPlan {
        let initial = try await negotiatePlayback(itemID: itemID, capabilities: capabilities)
        guard initial.mode != "direct", initial.resumePositionMS > 1000 else {
            return TitleClockPlan(plan: initial, resumeMS: initial.resumePositionMS)
        }
        guard initial.durationMS > 0 else {
            return TitleClockPlan(
                plan: initial,
                resumeMS: initial.resumePositionMS,
                streamOffsetSeconds: Double(initial.resumePositionMS) / 1000.0
            )
        }

        var fromTheTop = capabilities
        fromTheTop.startPositionMS = 0
        let fullTimeline: PlaybackPlan
        do {
            fullTimeline = try await negotiatePlayback(itemID: itemID, capabilities: fromTheTop)
        } catch {
            stopSessionInBackground(initial.sessionID)
            throw error
        }
        if fullTimeline.sessionID != initial.sessionID {
            stopSessionInBackground(initial.sessionID)
        }

        // `transcode` with `durationMS > 0` and `startPositionMS == 0` always serves a VOD playlist.
        guard fullTimeline.mode == "remux" else {
            return TitleClockPlan(plan: fullTimeline, resumeMS: initial.resumePositionMS)
        }

        if await isVODHLSPlaylist(streamPath: fullTimeline.streamURL) {
            if Task.isCancelled {
                stopSessionInBackground(fullTimeline.sessionID)
                throw CancellationError()
            }
            return TitleClockPlan(plan: fullTimeline, resumeMS: initial.resumePositionMS)
        }

        // EVENT fallback: stop the 0:00 FFmpeg session right away so no stray process keeps running,
        // then negotiate pre-seeked at the resume point and expose `streamOffsetSeconds`.
        let discardedID = fullTimeline.sessionID
        if Task.isCancelled {
            stopSessionInBackground(discardedID)
            throw CancellationError()
        }
        do {
            try await stopPlaybackSession(sessionID: discardedID)
        } catch {
            if Task.isCancelled || error is CancellationError {
                stopSessionInBackground(discardedID)
                throw CancellationError()
            }
        }
        try Task.checkCancellation()

        var preSeekedCaps = capabilities
        preSeekedCaps.startPositionMS = capabilities.startPositionMS ?? initial.resumePositionMS
        let preSeeked = try await negotiatePlayback(itemID: itemID, capabilities: preSeekedCaps)
        if Task.isCancelled {
            stopSessionInBackground(preSeeked.sessionID)
            throw CancellationError()
        }
        return TitleClockPlan(
            plan: preSeeked,
            resumeMS: preSeeked.resumePositionMS,
            streamOffsetSeconds: Double(preSeeked.resumePositionMS) / 1000.0
        )
    }

    /// Reports whether the HLS playlist at `streamPath` is a full-timeline VOD playlist (following
    /// a `master.m3u8` variant when needed).
    func isVODHLSPlaylist(streamPath: String, timeout: TimeInterval = 10) async -> Bool {
        guard let initialURL = resolveURL(streamPath),
              let body = await fetchHLSPlaylistText(url: initialURL, timeout: timeout) else {
            return false
        }
        if HLSPlaylistProbe.isVOD(body) { return true }
        if HLSPlaylistProbe.isMaster(body),
           let variantPath = HLSPlaylistProbe.firstVariantURI(inMasterPlaylist: body),
           let variantURL = URL(string: variantPath, relativeTo: initialURL)?.absoluteURL,
           let mediaBody = await fetchHLSPlaylistText(url: variantURL, timeout: timeout) {
            return HLSPlaylistProbe.isVOD(mediaBody)
        }
        return false
    }

    private func stopSessionInBackground(_ sessionID: String) {
        Task.detached { try? await self.stopPlaybackSession(sessionID: sessionID) }
    }
}
