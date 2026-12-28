import Foundation

/// Watch Together's sentences, worded like lune-web's `lib/lobbyStatus.ts`.
public enum TogetherText {
    /// "Sam", "Sam and Jo", "Sam, Jo and Ana", "Sam, Jo and 2 others".
    public static func names(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        case 3: return "\(names[0]), \(names[1]) and \(names[2])"
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) others"
        }
    }

    /// The word under someone's name in the lobby; nil while they simply haven't said they're ready.
    public static func lobbyStatus(_ member: TogetherMember) -> String? {
        if !member.canWatch { return "Can’t watch" }
        if member.status == .away { return "Away" }
        if member.playbackFailed { return "Can’t play" }
        return member.startReady ? "Ready" : nil
    }

    /// The one line under the lobby's people: what happens next, and who it's waiting for.
    public static func lobbyLine(room: TogetherRoom, memberID: String) -> String {
        let me = room.member(id: memberID)
        if let me, !me.canWatch {
            return "Your profile can’t watch this title. The others can start without you."
        }
        let others = room.members.filter {
            $0.id != memberID && $0.canWatch && $0.status != .away && !$0.startReady
        }
        let failed = others.filter(\.playbackFailed).map(\.displayName)
        if !failed.isEmpty {
            let starter = room.hostMemberID == memberID ? "You" : "The host"
            return "The video won’t play for \(names(failed)). \(starter) can start without them."
        }
        if me?.startReady == true {
            return others.isEmpty ? "Starting…" : "Waiting for \(names(others.map(\.displayName)))."
        }
        if room.members.count > 1 { return "It starts when everyone is ready." }
        if !room.invited.isEmpty {
            let verb = room.invited.count == 1 ? "hasn’t" : "haven’t"
            return "\(names(room.invited.map(\.displayName))) \(verb) joined yet. It starts as soon as you’re ready."
        }
        return "It’s just you so far. Invite someone to watch with you."
    }

    /// Why a Watch Together membership ended from the server's side; nil when the viewer left
    /// themselves or was replaced elsewhere.
    public static func closedNotice(for reason: TogetherCloseReason) -> String? {
        switch reason {
        case .removed:
            return "You were removed from the Watch Together room"
        case .roomEnded:
            return "Watch Together ended"
        case .left, .replaced, .error:
            return nil
        }
    }
}
