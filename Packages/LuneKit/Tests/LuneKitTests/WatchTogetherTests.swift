import Foundation
import Testing
@testable import LuneKit

private func makeRoom(
    seq: UInt64 = 1,
    epoch: UInt64 = 0,
    itemID: String = "item-1",
    state: TogetherPlaybackState = .playing,
    positionMS: Int64 = 10_000,
    anchorMS: Int64 = 1_000_000,
    durationMS: Int64? = nil
) -> TogetherRoom {
    TogetherRoom(
        id: "room",
        code: "ABCDEF",
        seq: seq,
        epoch: epoch,
        itemID: itemID,
        state: state,
        positionMS: positionMS,
        anchorServerTimeMS: anchorMS,
        serverTimeMS: anchorMS,
        durationMS: durationMS
    )
}

private func player(
    item: String? = "item-1",
    loaded: Bool = true,
    position: Double,
    playing: Bool,
    seeking: Bool = false,
    buffering: Bool = false,
    ended: Bool = false,
    rate: Double = 1
) -> TogetherPlayerSnapshot {
    TogetherPlayerSnapshot(
        itemID: item,
        isLoaded: loaded,
        positionSeconds: position,
        isPlaying: playing,
        isSeeking: seeking,
        isBuffering: buffering,
        hasEnded: ended,
        rate: rate
    )
}

@Suite("Watch Together join codes")
struct TogetherCodeTests {
    @Test("Normalizes case and separators like the server")
    func normalizes() {
        #expect(TogetherCode.normalize("abc-def") == "ABCDEF")
        #expect(TogetherCode.normalize(" a b c · 2 3 4 ") == "ABC234")
        #expect(TogetherCode.normalize("ÄBC-déf") == "BCDF")
    }

    @Test("Sanitized input is capped at six characters")
    func sanitizesInput() {
        #expect(TogetherCode.sanitizeInput("abc-defgh") == "ABCDEF")
        #expect(TogetherCode.sanitizeInput("ab") == "AB")
        #expect(TogetherCode.isComplete("ABC-DEF"))
        #expect(!TogetherCode.isComplete("ABC-DE"))
    }

    @Test("Formats complete codes as ABC-DEF")
    func formats() {
        #expect(TogetherCode.format("ABCDEF") == "ABC-DEF")
        #expect(TogetherCode.format("abcdef") == "ABC-DEF")
        #expect(TogetherCode.format("ABC") == "ABC")
    }
}

@Suite("Watch Together clock offset")
struct TogetherClockTests {
    @Test("Seeds the offset from a snapshot")
    func seeds() {
        let clock = TogetherClock(seedServerTimeMS: 10_500, localWallMS: 10_000)
        #expect(clock.offsetMS == 500)
        #expect(clock.serverNow(localWallMS: 20_000) == 20_500)
    }

    @Test("Uses the lowest-RTT sample of the last eight")
    func picksLowestRTT() {
        var clock = TogetherClock(seedServerTimeMS: 0, localWallMS: 0)
        // offset = server − (send + rtt/2)
        clock.addSample(serverTimeMS: 1_150, sendWallMS: 1_000, rttMS: 100) // 100
        clock.addSample(serverTimeMS: 2_030, sendWallMS: 2_000, rttMS: 20) // 20
        clock.addSample(serverTimeMS: 3_300, sendWallMS: 3_000, rttMS: 300) // 150
        #expect(clock.offsetMS == 20)
        #expect(clock.samples.count == 3)
    }

    @Test("Forgets samples older than the last eight")
    func keepsEight() {
        var clock = TogetherClock(seedServerTimeMS: 0, localWallMS: 0)
        clock.addSample(serverTimeMS: 1_005, sendWallMS: 1_000, rttMS: 2) // best: offset 4
        for i in 0 ..< 8 {
            clock.addSample(serverTimeMS: Int64(2_000 + i * 1_000 + 80), sendWallMS: Double(2_000 + i * 1_000), rttMS: 50)
        }
        #expect(clock.samples.count == TogetherClock.maxSamples)
        #expect(clock.offsetMS == 55)
    }
}

@Suite("Watch Together shared timeline")
struct TogetherTimelineTests {
    @Test("Paused rooms stay at position_ms")
    func paused() {
        let room = makeRoom(state: .paused, positionMS: 42_000, anchorMS: 1_000)
        #expect(TogetherTimeline.expectedPositionMS(room: room, serverNowMS: 99_000) == 42_000)
    }

    @Test("Playing rooms advance from the anchor")
    func playing() {
        let room = makeRoom(state: .playing, positionMS: 10_000, anchorMS: 1_000)
        #expect(TogetherTimeline.expectedPositionMS(room: room, serverNowMS: 3_500) == 12_500)
    }

    @Test("A future anchor holds at position_ms and counts down")
    func futureAnchor() {
        let room = makeRoom(state: .playing, positionMS: 10_000, anchorMS: 5_000)
        #expect(TogetherTimeline.expectedPositionMS(room: room, serverNowMS: 4_000) == 10_000)
        #expect(TogetherTimeline.isCountingDown(room: room, serverNowMS: 4_000))
        #expect(TogetherTimeline.countdownSeconds(room: room, serverNowMS: 3_400) == 2)
        #expect(!TogetherTimeline.isCountingDown(room: room, serverNowMS: 5_000))
    }

    @Test("Waiting rooms don't advance and the position is clamped to the duration")
    func clamps() {
        let waiting = makeRoom(state: .waiting, positionMS: 10_000, anchorMS: 1_000)
        #expect(TogetherTimeline.expectedPositionMS(room: waiting, serverNowMS: 50_000) == 10_000)
        let ending = makeRoom(state: .playing, positionMS: 59_000, anchorMS: 0, durationMS: 60_000)
        #expect(TogetherTimeline.expectedPositionMS(room: ending, serverNowMS: 5_000) == 60_000)
    }
}

@Suite("Watch Together rate nudge")
struct TogetherRateTests {
    @Test("Small drift inside the deadband keeps rate 1")
    func deadband() {
        var controller = TogetherRateController()
        #expect(controller.rate(forDrift: 0.02) == 1)
        #expect(!controller.isCorrecting)
    }

    @Test("Starts past 25 ms, keeps correcting until within 8 ms (hysteresis)")
    func hysteresis() {
        var controller = TogetherRateController()
        let ahead = controller.rate(forDrift: 0.03)
        #expect(controller.isCorrecting)
        #expect(abs(ahead - 0.985) < 1e-9) // ahead → slow down
        let stillCorrecting = controller.rate(forDrift: 0.015)
        #expect(controller.isCorrecting)
        #expect(abs(stillCorrecting - 0.9925) < 1e-9)
        #expect(controller.rate(forDrift: 0.005) == 1)
        #expect(!controller.isCorrecting)
        // Back under the start threshold: stays off.
        #expect(controller.rate(forDrift: 0.02) == 1)
    }

    @Test("Behind speeds up; the rate is clamped to 0.92…1.08")
    func clamps() {
        var controller = TogetherRateController()
        #expect(abs(controller.rate(forDrift: -0.1) - 1.05) < 1e-9)
        #expect(controller.rate(forDrift: -1.5) == 1.08)
        #expect(controller.rate(forDrift: 1.5) == 0.92)
    }
}

@Suite("Watch Together playhead estimate")
struct PlayheadEstimatorTests {
    @Test("Extrapolates while advancing, capped at one second")
    func extrapolates() {
        var estimator = PlayheadEstimator()
        estimator.setAdvancing(true, at: 0)
        estimator.sample(10, at: 100)
        #expect(abs(estimator.position(at: 100.05) - 10.05) < 1e-9)
        #expect(estimator.position(at: 105) == 11)
    }

    @Test("Applies the rate and folds elapsed time on changes")
    func rateChanges() {
        var estimator = PlayheadEstimator()
        estimator.setAdvancing(true, at: 0)
        estimator.sample(10, at: 0)
        estimator.setRate(1.08, at: 0.5)
        #expect(abs(estimator.position(at: 0.5) - 10.5) < 1e-9)
        #expect(abs(estimator.position(at: 1.0) - 11.04) < 1e-9)
        estimator.setAdvancing(false, at: 1.0)
        #expect(abs(estimator.position(at: 5.0) - 11.04) < 1e-9)
    }

    @Test("While paused, a settled seek reports its target")
    func pausedSeekSnaps() {
        var estimator = PlayheadEstimator()
        estimator.noteSeek(to: 30, at: 0)
        estimator.sample(30.033, at: 0.2) // frame timestamp, one frame past the target
        #expect(estimator.position(at: 0.3) == 30)
        estimator.sample(45, at: 1) // moved away (another seek elsewhere)
        #expect(estimator.position(at: 1.1) == 45)
    }
}

@Suite("Watch Together sync planner")
struct TogetherSyncPlannerTests {
    @Test("Large drift while playing seeks to the expected position, then cools down")
    func seeksOnLargeDrift() {
        var state = TogetherSyncState()
        let room = makeRoom(positionMS: 10_000, anchorMS: 0)
        let d1 = state.tick(room: room, serverNowMS: 5_000, canWatch: true, player: player(position: 30, playing: true), now: 100)
        #expect(d1.transport == .seek(toSeconds: 15))
        #expect(d1.status == .buffering)
        // Within a second of the seek, no new seek.
        let d2 = state.tick(room: room, serverNowMS: 5_200, canWatch: true, player: player(position: 30, playing: true), now: 100.2)
        #expect(d2.transport == .none)
    }

    @Test("Paused rooms snap within 40 ms and pause a playing player")
    func pausedSnap() {
        var state = TogetherSyncState()
        let room = makeRoom(state: .paused, positionMS: 10_000)
        let d1 = state.tick(room: room, serverNowMS: 0, canWatch: true, player: player(position: 10.03, playing: true), now: 0)
        #expect(d1.transport == .pause)
        let d2 = state.tick(room: room, serverNowMS: 0, canWatch: true, player: player(position: 10.06, playing: false), now: 1)
        #expect(d2.transport == .seek(toSeconds: 10))
    }

    @Test("Small drift while playing nudges the rate instead of seeking")
    func nudgesRate() {
        var state = TogetherSyncState()
        let room = makeRoom(positionMS: 10_000, anchorMS: 0)
        let d = state.tick(room: room, serverNowMS: 1_000, canWatch: true, player: player(position: 11.1, playing: true), now: 10)
        #expect(d.transport == .none)
        #expect(d.rate.map { abs($0 - 0.95) < 1e-9 } == true)
        #expect(d.status == .ready)
        #expect(d.epoch == 0)
    }

    @Test("A paused player plays once the shared anchor passes")
    func playsAtAnchor() {
        var state = TogetherSyncState()
        let room = makeRoom(positionMS: 10_000, anchorMS: 2_000)
        let before = state.tick(room: room, serverNowMS: 1_500, canWatch: true, player: player(position: 10, playing: false), now: 0)
        #expect(before.transport == .none)
        #expect(before.isCountingDown)
        let at = state.tick(room: room, serverNowMS: 2_000, canWatch: true, player: player(position: 10, playing: false), now: 0.5)
        #expect(at.transport == .play)
        #expect(!at.isCountingDown)
    }

    @Test("A local hold blocks corrections until the room's seq moves")
    func holds() {
        var state = TogetherSyncState()
        let room = makeRoom(seq: 4, positionMS: 10_000, anchorMS: 0)
        state.hold(for: TogetherSyncState.pauseHold, seq: 4, now: 0)
        let held = state.tick(room: room, serverNowMS: 0, canWatch: true, player: player(position: 10, playing: false), now: 1)
        #expect(held.transport == .none)
        let moved = makeRoom(seq: 5, positionMS: 10_000, anchorMS: 0)
        let released = state.tick(room: moved, serverNowMS: 0, canWatch: true, player: player(position: 10, playing: false), now: 1.1)
        #expect(released.transport == .play)
    }

    @Test("Another item or can_watch=false holds still and reports loading")
    func holdsForItem() {
        var state = TogetherSyncState()
        let room = makeRoom(itemID: "item-2")
        let d = state.tick(room: room, serverNowMS: 0, canWatch: true, player: player(item: "item-1", position: 5, playing: true, rate: 1.04), now: 0)
        #expect(d.transport == .pause)
        #expect(d.rate == 1)
        #expect(d.status == .loading)
        #expect(d.isHoldingForItem)
        let denied = state.tick(room: makeRoom(), serverNowMS: 0, canWatch: false, player: player(position: 5, playing: false), now: 0)
        #expect(denied.status == .loading)
    }

    @Test("Ready needs the current epoch; never reports below zero")
    func epochs() {
        var state = TogetherSyncState()
        let notLoaded = state.tick(room: makeRoom(epoch: 3), serverNowMS: 0, canWatch: true, player: player(loaded: false, position: 0, playing: false), now: 0)
        #expect(notLoaded.epoch == 0)
        #expect(notLoaded.status == .loading)
        let room = makeRoom(epoch: 3, state: .paused, positionMS: 10_000)
        let seeking = state.tick(room: room, serverNowMS: 0, canWatch: true, player: player(position: 10, playing: false, seeking: true), now: 0)
        #expect(seeking.status == .loading)
        #expect(seeking.epoch == 0)
        let settled = state.tick(room: room, serverNowMS: 0, canWatch: true, player: player(position: 10, playing: false), now: 2)
        #expect(settled.status == .ready)
        #expect(settled.epoch == 3)
    }

    @Test("A film that has ended here is opened again only when the room goes back into it")
    func replaysAfterTheEnd() {
        var state = TogetherSyncState()
        let atEnd = makeRoom(epoch: 1, positionMS: 100_000, anchorMS: 0)
        // The room's clock runs on past a file that stops early: nothing to seek, nobody to wait for.
        let ended = state.tick(room: atEnd, serverNowMS: 20_000, canWatch: true, player: player(position: 100, playing: false, ended: true), now: 0)
        #expect(ended.transport == .none)
        #expect(ended.status == .ready)
        #expect(ended.epoch == 1)
        let near = makeRoom(epoch: 2, positionMS: 97_000, anchorMS: 0)
        #expect(state.tick(room: near, serverNowMS: 0, canWatch: true, player: player(position: 100, playing: false, ended: true), now: 5).transport == .none)
        let rewound = makeRoom(epoch: 3, positionMS: 40_000, anchorMS: 0)
        let back = state.tick(room: rewound, serverNowMS: 0, canWatch: true, player: player(position: 100, playing: false, ended: true), now: 10)
        #expect(back.transport == .replay(fromSeconds: 40))
        #expect(back.status == .loading)
        #expect(back.epoch != 3)
    }

    @Test("Stalled while the room plays reports buffering")
    func buffering() {
        var state = TogetherSyncState()
        let room = makeRoom(positionMS: 10_000, anchorMS: 0)
        let d = state.tick(room: room, serverNowMS: 500, canWatch: true, player: player(position: 10.5, playing: true, buffering: true), now: 5)
        #expect(d.status == .buffering)
    }
}

@Suite("Watch Together DTOs & SSE")
struct TogetherDTOTests {
    @Test("Decodes a room snapshot from the server")
    func decodesRoom() throws {
        let json = #"""
        {"id":"r1","code":"ABCDEF","seq":7,"epoch":2,"item_id":"it","state":"playing","position_ms":1234,
         "anchor_server_time_ms":1700000000000,"server_time_ms":1700000000100,"duration_ms":5000000,
         "control_mode":"host","wait_for_all":true,"locked":false,"host_member_id":"m1","max_participants":8,
         "members":[{"id":"m1","user_id":"u1","display_name":"Sam","is_host":true,"status":"ready","can_watch":true,
         "position_ms":1200,"joined_at":"2026-12-09T10:00:00.123456789Z"},
         {"id":"m2","user_id":"u2","display_name":"Ana","avatar_icon":"moon","is_host":false,"status":"away","can_watch":false,
         "position_ms":0,"joined_at":"2026-12-09T10:01:00Z"}],
         "last_action":{"kind":"set_item","member_id":"m1","display_name":"Sam","position_ms":0,"at":"2026-12-09T10:02:00Z"},
         "created_at":"2026-12-09T10:00:00Z"}
        """#
        let room = try LuneDateCoding.makeDecoder().decode(TogetherRoom.self, from: Data(json.utf8))
        #expect(room.seq == 7)
        #expect(room.state == .playing)
        #expect(room.controlMode == .host)
        #expect(room.members.count == 2)
        #expect(room.members[1].status == .away)
        #expect(room.lastAction?.kind == .setItem)
        #expect(room.waitingOn.isEmpty)
    }

    @Test("SystemInfo watch_together_enabled defaults to false when absent")
    func systemInfoFlag() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let base = #"{"brand":"Lune","tagline":"t","version":"1","edge_mode":"local","setup_required":false"#
        let absent = try decoder.decode(SystemInfo.self, from: Data((base + "}").utf8))
        #expect(!absent.watchTogetherEnabled)
        let on = try decoder.decode(SystemInfo.self, from: Data((base + #","watch_together_enabled":true}"#).utf8))
        #expect(on.watchTogetherEnabled)
    }

    @Test("Parses named SSE events and dispatches on blank lines")
    func parsesSSE() {
        var parser = SSEMessageParser()
        #expect(parser.feed(": connected") == nil)
        #expect(parser.feed("") == nil)
        #expect(parser.feed("event: together.closed") == nil)
        #expect(parser.feed(#"data: {"reason":"removed"}"#) == nil)
        let message = parser.feed("")
        #expect(message == SSEMessageParser.Message(event: "together.closed", data: #"{"reason":"removed"}"#))
        if let message {
            #expect(TogetherStreamEvent.decode(message, decoder: JSONDecoder()) == .closed(.removed))
        }
        let unknownReason = SSEMessageParser.Message(event: "together.closed", data: #"{"reason":"weird"}"#)
        #expect(TogetherStreamEvent.decode(unknownReason, decoder: JSONDecoder()) == .closed(.roomEnded))
    }

    @Test("Decodes lobby state, start votes, pending invitees, overview invites, and people/groups")
    func decodesLobbyAndInvites() throws {
        let decoder = LuneDateCoding.makeDecoder()
        let roomJSON = #"""
        {"id":"r2","code":"K7Q2MX","seq":1,"epoch":0,"item_id":"it-1","state":"lobby","position_ms":45000,
         "anchor_server_time_ms":0,"server_time_ms":1700000000100,"control_mode":"everyone","wait_for_all":true,
         "locked":false,"host_member_id":"m1","max_participants":8,
         "members":[
           {"id":"m1","user_id":"u1","display_name":"Alex","is_host":true,"status":"ready","can_watch":true,"start_ready":true,"position_ms":45000},
           {"id":"m2","user_id":"u2","display_name":"Sam","is_host":false,"status":"loading","can_watch":true,"start_ready":false,"position_ms":0},
           {"id":"m3","user_id":"u3","display_name":"Jo","is_host":false,"status":"away","can_watch":true,"start_ready":false,"position_ms":0}
         ],
         "invited":[{"user_id":"u4","display_name":"Lee","invited_by":"Alex","invited_at":"2026-12-09T10:05:00Z"}],
         "last_action":{"kind":"ready","member_id":"m1","display_name":"Alex","position_ms":45000,"at":"2026-12-09T10:04:00Z"}}
        """#
        let room = try decoder.decode(TogetherRoom.self, from: Data(roomJSON.utf8))
        #expect(room.state == .lobby)
        #expect(room.lobbyVotes.voted == 1)
        #expect(room.lobbyVotes.total == 2) // away member excluded
        #expect(room.invited.count == 1)
        #expect(room.invited[0].displayName == "Lee")
        #expect(room.lastAction?.kind == .ready)

        // Lobby keeps the player paused at position_ms while preloading.
        var sync = TogetherSyncState()
        let tick = sync.tick(room: room, serverNowMS: 1_700_000_050_000, canWatch: true, player: player(item: "it-1", position: 45, playing: true), now: 1)
        #expect(tick.transport == .pause)
        #expect(tick.status == .ready)

        let overviewJSON = #"""
        {"joinable":[],"invites":[{"room_id":"r2","code":"K7Q2MX","item_id":"it-1","state":"lobby","from_user_id":"u1","from_display_name":"Alex","member_count":2,"invited_at":"2026-12-09T10:05:00Z"}]}
        """#
        let overview = try decoder.decode(TogetherOverview.self, from: Data(overviewJSON.utf8))
        #expect(overview.invites.count == 1)
        #expect(overview.invites[0].state == .lobby)
        #expect(overview.invites[0].fromDisplayName == "Alex")

        let peopleJSON = #"""
        {"people":[{"user_id":"u2","username":"sam","display_name":"Sam","favourite":true,"household":false}],
         "groups":[{"id":"g1","name":"Film Club","members":[{"user_id":"u2","username":"sam","display_name":"Sam","favourite":true,"household":false}]}],
         "invite_policy":"favourites"}
        """#
        let people = try decoder.decode(TogetherPeople.self, from: Data(peopleJSON.utf8))
        #expect(people.invitePolicy == .favourites)
        #expect(people.people.count == 1 && people.people[0].favourite)
        #expect(people.groups.count == 1 && people.groups[0].name == "Film Club")

        let resultsJSON = #"{"results":[{"name":"Sam","user_id":"u2","status":"invited"},{"name":"maya","status":"unavailable"}]}"#
        let results = try decoder.decode(TogetherInviteResponse.self, from: Data(resultsJSON.utf8))
        #expect(results.results.count == 2)
        #expect(results.results[0].status == .invited)
        #expect(results.results[1].status == .unavailable)

        let sse = ServerEvent.parseSSELine(#"data: {"type":"together.invites"}"#)
        #expect(sse?.type == ServerEvent.togetherInvites)
    }
}

private func member(
    _ name: String,
    ready: Bool = false,
    status: TogetherMemberStatus = .ready,
    canWatch: Bool = true,
    failed: Bool = false,
    isHost: Bool = false
) -> TogetherMember {
    TogetherMember(
        id: name, userID: name, displayName: name, isHost: isHost, status: status,
        canWatch: canWatch, startReady: ready, playbackFailed: failed
    )
}

@Suite("Watch Together sentences")
struct TogetherTextTests {
    private func lobby(_ members: [TogetherMember]) -> TogetherRoom {
        TogetherRoom(
            id: "room", code: "ABCDEF", seq: 1, epoch: 0, itemID: "item-1", state: .lobby,
            positionMS: 0, anchorServerTimeMS: 0, serverTimeMS: 0, hostMemberID: "Me", members: members
        )
    }

    @Test("Joins names in plain words")
    func names() {
        #expect(TogetherText.names(["Sam"]) == "Sam")
        #expect(TogetherText.names(["Sam", "Jo"]) == "Sam and Jo")
        #expect(TogetherText.names(["Sam", "Jo", "Ana"]) == "Sam, Jo and Ana")
        #expect(TogetherText.names(["Sam", "Jo", "Ana", "Kai"]) == "Sam, Jo and 2 others")
    }

    @Test("Says what happens next in the lobby")
    func lobbyLine() {
        #expect(TogetherText.lobbyLine(room: lobby([member("Me")]), memberID: "Me").hasPrefix("It’s just you"))
        #expect(TogetherText.lobbyLine(room: lobby([member("Me"), member("Sam")]), memberID: "Me")
            == "It starts when everyone is ready.")
        #expect(TogetherText.lobbyLine(room: lobby([member("Me", ready: true), member("Sam")]), memberID: "Me")
            == "Waiting for Sam.")
        #expect(TogetherText.lobbyLine(
            room: lobby([member("Me", ready: true), member("Sam", status: .away)]), memberID: "Me"
        ) == "Starting…")
        #expect(TogetherText.lobbyLine(room: lobby([member("Me"), member("Sam", failed: true)]), memberID: "Me")
            == "The video won’t play for Sam. You can start without them.")
        #expect(TogetherText.lobbyLine(room: lobby([member("Me", canWatch: false), member("Sam")]), memberID: "Me")
            .hasPrefix("Your profile can’t watch this title."))
    }

    @Test("The word under a name")
    func status() {
        #expect(TogetherText.lobbyStatus(member("Sam")) == nil)
        #expect(TogetherText.lobbyStatus(member("Sam", ready: true)) == "Ready")
        #expect(TogetherText.lobbyStatus(member("Sam", ready: true, status: .away)) == "Away")
        #expect(TogetherText.lobbyStatus(member("Sam", failed: true)) == "Can’t play")
        #expect(TogetherText.lobbyStatus(member("Sam", canWatch: false)) == "Can’t watch")
    }

    @Test("Closed notice is shown only for server-side removal or room end")
    func closedNotice() {
        #expect(TogetherText.closedNotice(for: .removed) == "You were removed from the Watch Together room")
        #expect(TogetherText.closedNotice(for: .roomEnded) == "Watch Together ended")
        #expect(TogetherText.closedNotice(for: .left) == nil)
        #expect(TogetherText.closedNotice(for: .replaced) == nil)
        #expect(TogetherText.closedNotice(for: .error) == nil)
    }
}

@Suite("Watch Together playback failure")
struct TogetherPlaybackFailedTests {
    @Test("A member from an older server hasn't failed")
    func decodesWithoutField() throws {
        let old = #"{"id":"m","user_id":"u","display_name":"Sam","is_host":false,"status":"ready","can_watch":true,"position_ms":0}"#
        #expect(try JSONDecoder().decode(TogetherMember.self, from: Data(old.utf8)).playbackFailed == false)
        let new = old.replacingOccurrences(of: "\"position_ms\"", with: "\"playback_failed\":true,\"position_ms\"")
        #expect(try JSONDecoder().decode(TogetherMember.self, from: Data(new.utf8)).playbackFailed)
    }

    @Test("The room doesn't wait for a member whose video failed")
    func waitingOn() {
        let room = TogetherRoom(
            id: "room", code: "ABCDEF", seq: 1, epoch: 0, itemID: "item-1", state: .waiting,
            positionMS: 0, anchorServerTimeMS: 0, serverTimeMS: 0,
            members: [member("Sam", status: .loading, failed: true), member("Jo", status: .loading)]
        )
        #expect(room.waitingOn.map(\.id) == ["Jo"])
    }
}
