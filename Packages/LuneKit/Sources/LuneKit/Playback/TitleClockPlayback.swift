import Foundation

/// Playback negotiation result for AetherEngine on the title's own clock.
public struct TitleClockPlan: Sendable, Equatable {
    /// The negotiated plan to pass to AetherEngine.
    public let plan: PlaybackPlan
    /// Where in the title to resume (ms), preserved from the first negotiation when a server HLS
    /// stream (`transcode` or `remux`) was re-negotiated from 0:00.
    public let resumeMS: Int64

    public init(plan: PlaybackPlan, resumeMS: Int64) {
        self.plan = plan
        self.resumeMS = resumeMS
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
    /// Direct Play and full-title HLS streams (`plan.resumePositionMS == 0`) seek locally to
    /// `startSeconds`; a pre-seeked HLS stream (e.g. when duration isn't known) already starts at
    /// `plan.resumePositionMS` and must not be seeked a second time.
    public func engineStartPosition(requestedStartMS: Int64?) -> Double? {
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
    /// covering `0..duration`: the engine starts it at the resume point and its clock is the
    /// title's own.
    func negotiateOnTitleClock(
        itemID: String,
        capabilities: ClientCapabilities
    ) async throws -> TitleClockPlan {
        let initial = try await negotiatePlayback(itemID: itemID, capabilities: capabilities)
        guard initial.mode != "direct",
              initial.resumePositionMS > 0,
              initial.durationMS > 0 else {
            return TitleClockPlan(plan: initial, resumeMS: initial.resumePositionMS)
        }
        var fromTheTop = capabilities
        fromTheTop.startPositionMS = 0
        do {
            let fullTimeline = try await negotiatePlayback(itemID: itemID, capabilities: fromTheTop)
            return TitleClockPlan(plan: fullTimeline, resumeMS: initial.resumePositionMS)
        } catch {
            let staleID = initial.sessionID
            Task.detached { try? await self.stopPlaybackSession(sessionID: staleID) }
            throw error
        }
    }
}
