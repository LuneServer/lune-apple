import Foundation
import Observation
import LuneKit

public enum DiscoverFilterKind: String, Hashable, Sendable {
    case genre
    case person
    case studio

    public var label: String {
        switch self {
        case .genre: return "Genre"
        case .person: return "Person"
        case .studio: return "Studio"
        }
    }
}

public enum AppDestination: Hashable, Sendable {
    case item(id: String)
    case series(libraryID: String, title: String)
    case discover(kind: DiscoverFilterKind, value: String)
    case recent(libraryID: String, name: String)
}

public struct PlaybackLaunchRequest: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let itemID: String
    public let title: String?
    public let startPositionMs: Int64?
    public let audioStreamIndex: Int?
    public let subtitleID: String?
    public let burnSubtitleStreamIndex: Int?

    public init(
        id: UUID = UUID(),
        itemID: String,
        title: String? = nil,
        startPositionMs: Int64? = nil,
        audioStreamIndex: Int? = nil,
        subtitleID: String? = nil,
        burnSubtitleStreamIndex: Int? = nil
    ) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.startPositionMs = startPositionMs
        self.audioStreamIndex = audioStreamIndex
        self.subtitleID = subtitleID
        self.burnSubtitleStreamIndex = burnSubtitleStreamIndex
    }
}

@Observable
@MainActor
public final class AppRouter {
    public var activePlayback: PlaybackLaunchRequest?
    public var libraryRefreshEpoch: Int = 0

    public init() {}

    public func play(
        itemID: String,
        title: String? = nil,
        startPositionMs: Int64? = nil,
        audioStreamIndex: Int? = nil,
        subtitleID: String? = nil,
        burnSubtitleStreamIndex: Int? = nil
    ) {
        activePlayback = PlaybackLaunchRequest(
            itemID: itemID,
            title: title,
            startPositionMs: startPositionMs,
            audioStreamIndex: audioStreamIndex,
            subtitleID: subtitleID,
            burnSubtitleStreamIndex: burnSubtitleStreamIndex
        )
    }

    public func dismissPlayback() {
        activePlayback = nil
        libraryRefreshEpoch &+= 1
    }

    public func notifyLibraryMutation() {
        libraryRefreshEpoch &+= 1
    }
}
