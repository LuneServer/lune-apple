import Foundation
import Observation
import LuneKit

/// App-wide Watch Together membership. It lives above the player (like lune-web's `App`), so
/// starting, joining, rejoining at launch, and leaving on sign-out / profile switch all go
/// through one place. The player follows `activeSession`.
@Observable
@MainActor
final class WatchTogetherCoordinator {
    /// The current membership, including one that has just closed (until the player has shown
    /// why). Use `activeSession` for a live one.
    private(set) var session: WatchTogetherSession?
    /// A room this session was still in at launch, offered for rejoining.
    var pendingRejoin: TogetherRoomResponse?
    /// Pending invitations waiting for this user, newest first.
    private(set) var invites: [TogetherInvite] = []
    /// Cached item details for pending invites so banners and lists can show the title.
    private(set) var inviteItems: [String: MediaItemDetailDTO] = [:]
    /// The most recently arrived live invite (shown as an alert/banner until dismissed or answered).
    var incomingInvite: TogetherInvite?
    /// Short-lived notice for an invite that arrived while watching something else.
    private(set) var inPlayerInviteNotice: String?
    /// Why answering an invite didn't work, shown as an alert until dismissed.
    var inviteError: String?

    @ObservationIgnored private let client: LuneClient
    @ObservationIgnored private var didCheckForExistingRoom = false
    @ObservationIgnored private var seenInviteKeys: Set<String> = []
    @ObservationIgnored private var fetchingItemIDs: Set<String> = []
    @ObservationIgnored private var inPlayerNoticeTask: Task<Void, Never>?

    init(client: LuneClient) {
        self.client = client
    }

    var activeSession: WatchTogetherSession? {
        guard let session, !session.isClosed else { return nil }
        return session
    }

    // MARK: Joining & leaving

    /// Starts a room for `itemID` in the lobby at `positionMS`.
    @discardableResult
    func create(itemID: String, positionMS: Int64 = 0) async throws -> WatchTogetherSession {
        let response = try await client.createTogetherRoom(itemID: itemID, startPositionMS: positionMS)
        return adopt(response)
    }

    /// Joins by code. The caller opens the player on `room.itemID` at `expectedPositionMS()`.
    @discardableResult
    func join(code: String) async throws -> WatchTogetherSession {
        let response = try await client.joinTogetherRoom(code: code)
        return adopt(response)
    }

    /// Joins from an invite. On failure says why in `inviteError` and drops invites that are gone.
    func answerJoin(_ invite: TogetherInvite) async -> WatchTogetherSession? {
        do {
            return try await acceptInvite(invite)
        } catch {
            await inviteFailed(error, fallback: "Couldn’t join the room. Try again.")
            return nil
        }
    }

    /// Declines an invite. On failure says why in `inviteError`.
    func answerDecline(_ invite: TogetherInvite) async {
        do {
            try await declineInvite(invite)
        } catch {
            await inviteFailed(error, fallback: "Couldn’t decline the invite. Try again.")
        }
    }

    private func inviteFailed(_ error: Error, fallback: String) async {
        if !(error is CancellationError) {
            inviteError = Self.message(for: error, fallback: fallback)
        }
        await refreshInvites(enabled: true, notifyNew: false)
    }

    /// Accepts a pending invite (works even if the room is locked).
    @discardableResult
    func acceptInvite(_ invite: TogetherInvite) async throws -> WatchTogetherSession {
        let response = try await client.acceptTogetherInvite(roomID: invite.roomID)
        invites.removeAll { $0.roomID == invite.roomID }
        if incomingInvite?.roomID == invite.roomID { incomingInvite = nil }
        return adopt(response)
    }

    /// Declines a pending invite on the server.
    func declineInvite(_ invite: TogetherInvite) async throws {
        try await client.declineTogetherInvite(roomID: invite.roomID)
        invites.removeAll { $0.roomID == invite.roomID }
        if incomingInvite?.roomID == invite.roomID { incomingInvite = nil }
    }

    /// Makes `response` the current membership and starts following it.
    @discardableResult
    func adopt(_ response: TogetherRoomResponse) -> WatchTogetherSession {
        if let session, session.roomID == response.room.id, session.memberID == response.memberID, !session.isClosed {
            return session
        }
        session?.stop()
        let next = WatchTogetherSession(response: response, client: client)
        session = next
        pendingRejoin = nil
        invites.removeAll { $0.roomID == response.room.id }
        if incomingInvite?.roomID == response.room.id { incomingInvite = nil }
        next.start()
        return next
    }

    /// Leaves the current room (best effort).
    func leave() async {
        guard let current = session else { return }
        session = nil
        if !current.isClosed {
            await current.leave()
        } else {
            current.stop()
        }
    }

    /// Drops a membership that has closed (after the player has shown why).
    func discardClosedSession() {
        guard let session, session.isClosed else { return }
        self.session = nil
    }

    // MARK: Launch

    /// On launch, finds a room this session is still in (the app was quit or crashed mid-room)
    /// and offers it through `pendingRejoin`, while also populating pending `invites`. Runs once per sign-in.
    func checkForExistingRoom(enabled: Bool) async {
        guard enabled, !didCheckForExistingRoom, session == nil else { return }
        didCheckForExistingRoom = true
        guard let overview = try? await client.togetherOverview() else { return }
        applyInvites(overview.invites, notifyNew: false, isPlaying: false)
        if session == nil, let current = overview.current {
            pendingRejoin = current
        }
    }

    /// Refreshes pending invitations (called on `together.invites` SSE events and on foreground).
    func refreshInvites(enabled: Bool, notifyNew: Bool = true, isPlaying: Bool = false) async {
        guard enabled else {
            invites = []
            incomingInvite = nil
            return
        }
        guard let overview = try? await client.togetherOverview() else { return }
        applyInvites(overview.invites, notifyNew: notifyNew, isPlaying: isPlaying)
    }

    private func applyInvites(_ latest: [TogetherInvite], notifyNew: Bool, isPlaying: Bool) {
        let activeRoomID = activeSession?.roomID
        let filtered = latest.filter { $0.roomID != activeRoomID }
        invites = filtered
        if let currentBanner = incomingInvite, !filtered.contains(where: { $0.roomID == currentBanner.roomID }) {
            incomingInvite = nil
        }

        let keys = Set(filtered.map(Self.inviteKey))
        if notifyNew, let newest = filtered.first(where: { !seenInviteKeys.contains(Self.inviteKey($0)) }) {
            if isPlaying {
                showInPlayerInviteNotice(for: newest)
            } else if incomingInvite == nil {
                presentIncomingInviteAfterPrefetch(newest)
            }
        }
        seenInviteKeys.formUnion(keys)

        for inv in filtered {
            prefetchItem(id: inv.itemID)
        }
    }

    private func presentIncomingInviteAfterPrefetch(_ invite: TogetherInvite) {
        Task { [weak self] in
            guard let self else { return }
            if self.inviteItems[invite.itemID] == nil,
               let detail = try? await self.client.itemDetail(id: invite.itemID) {
                self.inviteItems[invite.itemID] = detail
            }
            guard self.incomingInvite == nil,
                  self.invites.contains(where: { $0.roomID == invite.roomID }) else { return }
            self.incomingInvite = invite
        }
    }

    private func prefetchItem(id: String) {
        guard inviteItems[id] == nil, !fetchingItemIDs.contains(id) else { return }
        fetchingItemIDs.insert(id)
        Task { [weak self] in
            defer { self?.fetchingItemIDs.remove(id) }
            guard let self, let detail = try? await self.client.itemDetail(id: id) else { return }
            self.inviteItems[id] = detail
        }
    }

    private func showInPlayerInviteNotice(for invite: TogetherInvite) {
        inPlayerNoticeTask?.cancel()
        Task { [weak self] in
            guard let self else { return }
            if self.inviteItems[invite.itemID] == nil,
               let detail = try? await self.client.itemDetail(id: invite.itemID) {
                self.inviteItems[invite.itemID] = detail
            }
            let title = self.itemTitle(for: invite)
            self.inPlayerInviteNotice = "\(invite.fromDisplayName) invited you to watch \(title) — check Home or Settings ▸ Watch Together"
            self.inPlayerNoticeTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard let self, !Task.isCancelled else { return }
                self.inPlayerInviteNotice = nil
            }
        }
    }

    func itemTitle(for invite: TogetherInvite) -> String {
        guard let item = inviteItems[invite.itemID] else { return "something" }
        if let series = item.seriesTitle, !series.isEmpty,
           let s = item.seasonNumber, let e = item.episodeNumber,
           let code = EpisodeCode.format(season: s, episode: e) {
            return "\(series) \(EpisodeCode.unbreakable(code))"
        }
        if let year = item.year, year > 0 {
            return "\(item.title) (\(year))"
        }
        return item.title
    }

    private static func inviteKey(_ invite: TogetherInvite) -> String {
        let stamp = invite.invitedAt.map { String(Int64($0.timeIntervalSince1970)) } ?? ""
        return "\(invite.roomID):\(stamp)"
    }

    /// Declines the launch offer and leaves that room. Takes the offer itself: the alert clears
    /// `pendingRejoin` as it dismisses, before this runs.
    func declineRejoin(_ pending: TogetherRoomResponse) async {
        if pendingRejoin?.room.id == pending.room.id { pendingRejoin = nil }
        try? await client.removeTogetherMember(roomID: pending.room.id, memberID: "me")
    }

    /// Household rooms the user may join (for the join screen).
    func joinableRooms() async -> [TogetherRoomSummary] {
        guard let overview = try? await client.togetherOverview() else { return [] }
        applyInvites(overview.invites, notifyNew: false, isPlaying: false)
        return overview.joinable
    }

    /// Resets per-account state (sign-out, profile switch). Signing out leaves the room first.
    /// After a profile switch the server has already ended the old sign-in, so there is nothing to
    /// send: the room drops this member by itself once its heartbeats stop.
    func resetForAccountChange(leavingRoom: Bool = true) async {
        if leavingRoom {
            await leave()
        } else {
            session?.stop()
            session = nil
        }
        pendingRejoin = nil
        invites = []
        incomingInvite = nil
        inviteError = nil
        inPlayerInviteNotice = nil
        inPlayerNoticeTask?.cancel()
        inPlayerNoticeTask = nil
        seenInviteKeys = []
        inviteItems = [:]
        fetchingItemIDs = []
        didCheckForExistingRoom = false
    }

    // MARK: Copy

    /// A user-facing message for a failed Watch Together request. The server's details are
    /// sentence fragments ("the host has locked this room"); capitalize them.
    static func message(for error: Error, fallback: String = "Watch Together request failed") -> String {
        guard let apiError = error as? LuneAPIError,
              let description = apiError.errorDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
              !description.isEmpty else { return fallback }
        return description.prefix(1).uppercased() + description.dropFirst()
    }

    /// "Sam", "Sam and Ana", "Sam, Ana and 2 more".
    static func formatNames(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }
}
