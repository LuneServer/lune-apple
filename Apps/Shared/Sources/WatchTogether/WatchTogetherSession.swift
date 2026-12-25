import Foundation
import Observation
import LuneKit

/// One membership in a Watch Together room.
///
/// Follows the room over SSE (`GET /api/v1/together/{id}/events`), reports this client's player
/// status every 2 s (and at once when the status or epoch changes), and estimates the offset
/// between this device's clock and the server's from heartbeat round trips, so
/// `expectedPositionMS()` lines every participant up on the same timeline.
///
/// Port of lune-web's `WatchTogetherSession` (`web/src/lib/watchTogether.ts`).
@Observable
@MainActor
final class WatchTogetherSession {
    static let heartbeatInterval: Duration = .seconds(2)

    let roomID: String
    let memberID: String
    private(set) var room: TogetherRoom
    private(set) var closedReason: TogetherCloseReason?
    /// The people and groups this user can invite, fetched when the room opens so the invite panel
    /// has its list from the start. Nil until the first answer.
    private(set) var people: TogetherPeople?

    @ObservationIgnored private let client: LuneClient
    @ObservationIgnored private var clock: TogetherClock
    @ObservationIgnored private var local = (status: TogetherLocalStatus.loading, positionMS: Int64(0), epoch: UInt64(0))
    /// This player has given up on the title; sent with every heartbeat until it tries again.
    @ObservationIgnored private var playbackFailed = false
    /// Cleared once the server has refused `playback_failed` (v0.10.2 and older).
    @ObservationIgnored private var serverKnowsPlaybackFailed = true
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeatInFlight = false
    @ObservationIgnored private var heartbeatQueued = false
    @ObservationIgnored private var isStarted = false

    init(response: TogetherRoomResponse, client: LuneClient) {
        self.roomID = response.room.id
        self.memberID = response.memberID
        self.room = response.room
        self.client = client
        // Rough initial offset from the response; refined by heartbeats.
        self.clock = TogetherClock(seedServerTimeMS: response.room.serverTimeMS, localWallMS: Self.wallMS())
    }

    // MARK: Derived state

    var me: TogetherMember? { room.member(id: memberID) }
    var isHost: Bool { room.hostMemberID == memberID }
    var isInLobby: Bool { room.state == .lobby }
    var canControl: Bool { room.controlMode == .everyone || isHost }
    var canWatch: Bool { me?.canWatch ?? true }
    var isClosed: Bool { closedReason != nil }

    /// Server-clock "now" in Unix ms.
    func serverNowMS() -> Double {
        clock.serverNow(localWallMS: Self.wallMS())
    }

    /// Where the shared timeline is right now, in ms.
    func expectedPositionMS() -> Double {
        TogetherTimeline.expectedPositionMS(room: room, serverNowMS: serverNowMS())
    }

    // MARK: Lifecycle

    func start() {
        guard !isStarted, closedReason == nil else { return }
        isStarted = true
        openStream()
        Task { await refreshPeople() }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.sendHeartbeat()
                try? await Task.sleep(for: Self.heartbeatInterval)
            }
        }
    }

    /// Stops syncing without leaving the room.
    func stop() {
        isStarted = false
        heartbeatTask?.cancel()
        heartbeatTask = nil
        streamTask?.cancel()
        streamTask = nil
    }

    /// Leaves the room (best effort) and closes the session.
    func leave() async {
        stop()
        close(.left)
        try? await client.removeTogetherMember(roomID: roomID, memberID: "me")
    }

    // MARK: Reporting & control

    /// Records this client's player status; status or epoch changes are sent immediately.
    func report(status: TogetherLocalStatus, positionMS: Int64, epoch: UInt64) {
        let changed = status != local.status || epoch != local.epoch
        local = (status, max(0, positionMS), epoch)
        if changed {
            Task { await sendHeartbeat() }
        }
    }

    /// Tells the room whether this player has stopped with an error, so nobody waits for it.
    func report(playbackFailed failed: Bool) {
        guard failed != playbackFailed else { return }
        playbackFailed = failed
        Task { await sendHeartbeat() }
    }

    @discardableResult
    func control(_ action: TogetherControlAction, positionMS: Int64? = nil, itemID: String? = nil) async throws -> TogetherRoom {
        let updated = try await client.controlTogetherRoom(id: roomID, action: action, positionMS: positionMS, itemID: itemID)
        apply(updated)
        return updated
    }

    /// Votes ready / not ready to start while the room is in the lobby.
    func setStartReady(_ ready: Bool) async throws {
        _ = try await control(ready ? .ready : .unready)
    }

    /// Starts playback from the lobby without waiting for every vote (host only).
    func startNow() async throws {
        _ = try await control(.start)
    }

    /// Invites people into the room by exact username, known user IDs, or saved group IDs.
    func invite(
        usernames: [String]? = nil,
        userIDs: [String]? = nil,
        groupIDs: [String]? = nil
    ) async throws -> [TogetherInviteResult] {
        try await client.inviteToTogetherRoom(
            roomID: roomID,
            usernames: usernames,
            userIDs: userIDs,
            groupIDs: groupIDs
        )
    }

    /// Refetches the people who can be invited; the list on screen stays if that fails.
    func refreshPeople() async {
        guard let latest = try? await client.togetherPeople(), latest != people else { return }
        people = latest
    }

    /// Stars someone at once, and takes it back if the server refuses.
    func setFavourite(_ favourite: Bool, for person: TogetherPerson) async throws {
        people = people?.settingFavourite(favourite, userID: person.userID)
        do {
            try await client.setTogetherFavourite(userID: person.userID, favourite: favourite)
        } catch {
            people = people?.settingFavourite(!favourite, userID: person.userID)
            throw error
        }
    }

    func updateSettings(controlMode: TogetherControlMode? = nil, waitForAll: Bool? = nil, locked: Bool? = nil) async throws {
        let updated = try await client.updateTogetherRoom(id: roomID, controlMode: controlMode, waitForAll: waitForAll, locked: locked)
        apply(updated)
    }

    func removeMember(_ id: String) async throws {
        try await client.removeTogetherMember(roomID: roomID, memberID: id)
    }

    // MARK: Internals

    private func close(_ reason: TogetherCloseReason) {
        guard closedReason == nil else { return }
        stop()
        closedReason = reason
    }

    private func apply(_ snapshot: TogetherRoom) {
        guard closedReason == nil, snapshot.id == roomID else { return }
        // Member-only changes keep the same seq, so accept equal seqs.
        guard snapshot.seq >= room.seq else { return }
        if snapshot != room {
            room = snapshot
        }
    }

    private func openStream() {
        guard streamTask == nil else { return }
        let events = client.togetherEvents(roomID: roomID)
        streamTask = Task { [weak self] in
            var refused = false
            for await event in events {
                guard let self, !Task.isCancelled else { return }
                switch event {
                case .connected:
                    break
                case .state(let snapshot):
                    self.apply(snapshot)
                case .closed(let reason):
                    self.close(reason)
                    return
                case .refused:
                    refused = true
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.streamTask = nil
            if refused {
                // A refused stream (403/404) closes for good: find out whether the room is gone.
                await self.resync(reopenStream: true)
            }
        }
    }

    private func resync(reopenStream: Bool = false) async {
        do {
            let response = try await client.togetherRoom(id: roomID)
            apply(response.room)
            if reopenStream, isStarted, streamTask == nil {
                try? await Task.sleep(for: .seconds(1))
                if isStarted, streamTask == nil, closedReason == nil { openStream() }
            }
        } catch {
            handleMembershipError(error)
        }
    }

    private func handleMembershipError(_ error: Error) {
        guard let status = (error as? LuneAPIError)?.httpStatus else { return }
        if status == 404 {
            close(.roomEnded)
        } else if status == 403 {
            close(.removed)
        }
    }

    private func sendHeartbeat() async {
        guard isStarted, closedReason == nil else { return }
        if heartbeatInFlight {
            heartbeatQueued = true
            return
        }
        heartbeatInFlight = true
        defer {
            heartbeatInFlight = false
            if heartbeatQueued {
                heartbeatQueued = false
                Task { await sendHeartbeat() }
            }
        }
        let sentAt = ProcessInfo.processInfo.systemUptime
        let sentWall = Self.wallMS()
        let snapshot = local
        let failed = playbackFailed && serverKnowsPlaybackFailed
        do {
            let ack = try await client.togetherHeartbeat(
                id: roomID,
                status: snapshot.status,
                positionMS: snapshot.positionMS,
                epoch: snapshot.epoch,
                playbackFailed: failed
            )
            let rttMS = (ProcessInfo.processInfo.systemUptime - sentAt) * 1000
            clock.addSample(serverTimeMS: ack.serverTimeMS, sendWallMS: sentWall, rttMS: rttMS)
            if ack.seq > room.seq {
                // Missed an SSE update (reconnecting); fetch the snapshot.
                Task { await resync() }
            }
        } catch {
            if failed, (error as? LuneAPIError)?.httpStatus == 422 {
                // An older server refuses the whole heartbeat over the extra field: go on without it.
                serverKnowsPlaybackFailed = false
                heartbeatQueued = true
                return
            }
            handleMembershipError(error)
        }
    }

    private static func wallMS() -> Double {
        Date().timeIntervalSince1970 * 1000
    }
}
