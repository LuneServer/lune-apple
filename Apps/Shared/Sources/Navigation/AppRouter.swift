import Foundation
import Observation
import SwiftUI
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
    case collection(id: String)
    /// A library grid. The iPhone Library tab pushes these; the iPad / tvOS sidebars show them as tabs.
    case library(LibraryDTO)
    case myList
    case collections
}

public struct PlaybackLaunchRequest: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let itemID: String
    public let title: String?
    public let startPositionMs: Int64?
    public let audioStreamIndex: Int?
    public let subtitleID: String?
    public let burnSubtitleStreamIndex: Int?

    /// `subtitleID` for "the viewer chose no subtitles". nil means "use the server's pick".
    public static let subtitlesOffID = "off"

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
    public var activePlayback: PlaybackLaunchRequest? {
        didSet {
            // Clear any pre-playback notice so it isn't frozen behind the player and replayed on exit.
            if activePlayback != nil { notice = nil }
        }
    }
    public var showProfileSwitcher: Bool = false
    /// tvOS 27+: Settings is a footer button that opens full screen rather than a tab.
    public var showSettings: Bool = false
    /// tvOS 27+: Notifications is a footer button that opens full screen rather than a tab.
    public var showNotifications: Bool = false
    public var libraryRefreshEpoch: Int = 0
    /// The short line on screen now, if any (`showNotice`).
    var notice: AppNotice?
    /// Queued deep link (e.g. from the tvOS Top Shelf) consumed once the signed-in shell is ready.
    public var pendingDeepLink: TopShelfDeepLink?

    /// When `libraryRefreshEpoch` last moved (or the app first loaded), for `refreshIfStale`.
    private var lastRefreshAt = Date()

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
        bumpRefreshEpoch()
    }

    /// Closes the player and reloads the lists once the last position is saved, so Continue
    /// Watching has the new one. A slow save doesn't hold everything else up: they reload after a
    /// few seconds, and once more when it is done.
    public func dismissPlayback(afterSaving save: Task<Void, Never>?) {
        activePlayback = nil
        guard let save else {
            bumpRefreshEpoch()
            return
        }
        let early = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { bumpRefreshEpoch() }
        }
        Task {
            await save.value
            early.cancel()
            bumpRefreshEpoch()
        }
    }

    public func notifyLibraryMutation() {
        bumpRefreshEpoch()
    }

    public func handleDeepLink(_ url: URL) {
        guard let link = TopShelfDeepLink(url: url) else { return }
        pendingDeepLink = link
    }

    /// Refetches libraries, Home (Continue Watching, Next Up, Recently Added) and every
    /// visible list when the data is older than `minimumInterval`. Called when the app
    /// returns to the foreground and when the user switches tabs, so changes made on the
    /// server or another client (a new library, progress from lune-web) show up without
    /// relaunching. Skipped during playback.
    public func refreshIfStale(minimumInterval: TimeInterval) {
        guard activePlayback == nil,
              Date().timeIntervalSince(lastRefreshAt) >= minimumInterval else { return }
        bumpRefreshEpoch()
    }

    private func bumpRefreshEpoch() {
        lastRefreshAt = Date()
        libraryRefreshEpoch &+= 1
    }
}

// MARK: - Navigation Action Environment

private struct LuneNavigateKey: EnvironmentKey {
    static let defaultValue: @MainActor (AppDestination) -> Void = { _ in }
}

extension EnvironmentValues {
    var luneNavigate: @MainActor (AppDestination) -> Void {
        get { self[LuneNavigateKey.self] }
        set { self[LuneNavigateKey.self] = newValue }
    }
}
