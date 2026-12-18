import CoreGraphics
import SwiftUI

/// What the room is lit by: the screens on view publish an artwork path, and `LuneAmbientWash`
/// draws whatever this settles on. One instance per app shell, in the environment.
///
/// **Who wins.** Each screen that wants the wash calls `.luneAmbientSource(_:followsFocus:)`,
/// which registers it while it is on screen (`onAppear` … `onDisappear`). The screen that
/// appeared last is in front: pushing a page puts it on top, popping back removes it and the page
/// beneath takes over again, and switching tabs swaps one tab's screen for the other's. Within a
/// screen that follows focus, the focused card (`luneAmbientFocusSource`) beats the screen's own
/// picture, and when focus leaves the cards the screen's picture comes back. With no screen
/// registered (Settings, Requests) the room is plain canvas.
///
/// **When.** A new picture is committed only after it has rested for `LuneAmbient.focusRest`, so a
/// long swipe never strobes. A screen that shows no picture yet (still loading) keeps the previous
/// colour for `LuneAmbient.emptyHold` before the room fades to canvas.
@MainActor
@Observable
public final class LuneAmbientFocus {
    /// The artwork path the wash is showing (or fading to). `nil`: plain canvas.
    public private(set) var committedPath: String?

    /// The picture the front screen is about to show (or the one focus has just landed on, before
    /// it has rested), so `LuneAmbientWash` can render it ahead and switch the moment it commits.
    public private(set) var upcomingPath: String?

    /// The picture stack, oldest first. Each new one fades in over the rest; the ones beneath
    /// are removed once it has settled.
    private(set) var layers: [LuneAmbientLayer] = []

    /// The wash's frame in global coordinates, so a `LuneAmbientWashSlice` can line up with it.
    var washFrame: CGRect = .zero

    @ObservationIgnored private var scopes: [LuneAmbientScope] = []
    @ObservationIgnored private var pendingCommit: Task<Void, Never>?
    @ObservationIgnored private var nextLayerID = 0
    @ObservationIgnored private var renderCache: [LuneAmbientRenderKey: CGImage] = [:]
    @ObservationIgnored private var renderCacheOrder: [LuneAmbientRenderKey] = []
    @ObservationIgnored private var rendersInFlight: [LuneAmbientRenderKey: Task<CGImage?, Never>] = [:]

    /// Finished washes kept for revisits (about 150 KB each).
    private static let renderCacheLimit = 16

    public init() {}

    // MARK: - Sources

    func activate(_ scope: LuneAmbientScope) {
        scopes.removeAll { $0 === scope }
        scopes.append(scope)
        scope.room = self
        scheduleCommit()
    }

    func deactivate(_ scope: LuneAmbientScope) {
        let wasFront = scopes.last === scope
        scopes.removeAll { $0 === scope }
        if wasFront { scheduleCommit() }
    }

    func scopeDidChange(_ scope: LuneAmbientScope) {
        guard scopes.last === scope else { return }
        scheduleCommit()
    }

    /// Debounces the front screen's picture into `committedPath`.
    private func scheduleCommit() {
        let target = scopes.last?.resolvedPath
        let upcoming = scopes.last?.upcomingPath ?? target
        if upcoming != upcomingPath { upcomingPath = upcoming }
        guard target != committedPath else {
            pendingCommit?.cancel()
            pendingCommit = nil
            return
        }
        // A screen whose picture is already settled (it reports what is on screen) commits at
        // once, so the room changes with the picture instead of a rest after it.
        if let front = scopes.last, front.commitsImmediately, !front.isFocusLed, target != nil {
            pendingCommit?.cancel()
            pendingCommit = nil
            committedPath = target
            return
        }
        // A screen with nothing to show yet holds the previous colour a little longer.
        let delay = target == nil && !scopes.isEmpty ? LuneAmbient.emptyHold : LuneAmbient.focusRest
        pendingCommit?.cancel()
        pendingCommit = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.committedPath = self.scopes.last?.resolvedPath
            self.pendingCommit = nil
        }
    }

    // MARK: - Layers

    /// Fades `content` in over what is showing (or swaps it straight in under Reduce Motion).
    func present(_ content: LuneAmbientLayer.Content, reduceMotion: Bool) {
        if case let .image(image) = content,
           case let .image(top)? = layers.last?.content,
           top === image {
            return
        }
        if case .canvas = content {
            // Already plain canvas, or already fading to it.
            if layers.isEmpty { return }
            if case .canvas? = layers.last?.content { return }
        }

        nextLayerID &+= 1
        let layer = LuneAmbientLayer(id: nextLayerID, content: content)

        if reduceMotion {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if case .canvas = content {
                    layers = []
                } else {
                    var settled = layer
                    settled.isSettled = true
                    layers = [settled]
                }
            }
            return
        }

        withAnimation(LuneMotion.ambient, completionCriteria: .logicallyComplete) {
            layers.append(layer)
            if layers.count > LuneAmbient.maxLayers {
                layers.removeFirst(layers.count - LuneAmbient.maxLayers)
            }
        } completion: { [weak self] in
            self?.settle(layer.id)
        }
    }

    /// Once a layer is fully in, nothing beneath it can show: drop those.
    private func settle(_ id: Int) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if case .canvas = layers[index].content, index == layers.count - 1 {
                layers = []
                return
            }
            layers.removeFirst(index)
            layers[0].isSettled = true
        }
    }

    // MARK: - Render cache

    func cachedRender(for key: LuneAmbientRenderKey) -> CGImage? {
        renderCache[key]
    }

    /// The finished wash for `key`: from the cache, from a render already under way (the wash may
    /// have started it ahead, for `upcomingPath`), or rendered now with `make`. A render runs to
    /// the end and is cached even if the caller stops waiting, so a picture rendered ahead is
    /// ready when it commits. `nil`: the artwork failed to load.
    func render(
        _ key: LuneAmbientRenderKey,
        using make: @escaping @MainActor () async -> CGImage?
    ) async -> CGImage? {
        if let cached = renderCache[key] { return cached }
        if let running = rendersInFlight[key] { return await running.value }
        let task = Task { @MainActor in await make() }
        rendersInFlight[key] = task
        let image = await task.value
        rendersInFlight[key] = nil
        if let image { storeRender(image, for: key) }
        return image
    }

    private func storeRender(_ image: CGImage, for key: LuneAmbientRenderKey) {
        if renderCache.updateValue(image, forKey: key) == nil {
            renderCacheOrder.append(key)
        }
        while renderCacheOrder.count > Self.renderCacheLimit {
            renderCache[renderCacheOrder.removeFirst()] = nil
        }
    }
}

/// One picture in the wash stack.
struct LuneAmbientLayer: Identifiable {
    enum Content {
        /// A finished wash bitmap (blurred, saturated and veiled), stretched over the whole room.
        case image(CGImage)
        /// Back to plain canvas.
        case canvas
    }

    let id: Int
    let content: Content
    /// Fully faded in, with nothing left beneath it.
    var isSettled = false
}

/// Everything that decides how a picture is rendered into the wash.
struct LuneAmbientRenderKey: Hashable {
    let path: String
    /// The room's size in points, rounded so resizes don't re-render for a few points.
    let size: CGSize
    let isDark: Bool

    init(path: String, size: CGSize, isDark: Bool) {
        self.path = path
        self.size = CGSize(width: (size.width / 32).rounded() * 32, height: (size.height / 32).rounded() * 32)
        self.isDark = isDark
    }
}

/// One screen's claim on the room while it is on view.
@MainActor
final class LuneAmbientScope {
    weak var room: LuneAmbientFocus?
    var followsFocus = false
    /// The screen's path is what is already on screen (`luneAmbientSource(_:followsFocus:immediate:)`).
    var commitsImmediately = false
    var screenPath: String?
    /// The picture the screen is about to show, rendered ahead (`luneAmbientSource(_:upcoming:…)`).
    var announcedPath: String?
    private var focusedPath: String?
    /// A focused card, not the screen's own picture, is lighting the room.
    var isFocusLed: Bool { followsFocus && focusedPath != nil }

    var resolvedPath: String? {
        (followsFocus ? focusedPath : nil) ?? screenPath
    }

    /// What to render ahead: a focused card's picture leads, as it does for `resolvedPath`.
    var upcomingPath: String? {
        (followsFocus ? focusedPath : nil) ?? announcedPath ?? resolvedPath
    }

    func setScreenPath(_ path: String?) {
        guard path != screenPath else { return }
        screenPath = path
        room?.scopeDidChange(self)
    }

    func setAnnouncedPath(_ path: String?) {
        guard path != announcedPath else { return }
        announcedPath = path
        room?.scopeDidChange(self)
    }

    /// Which card set `focusedPath`. Cards are told apart by a token rather than their artwork:
    /// two cards often share a poster (episodes of one series), and when focus moves between them
    /// the old card's "unfocused" can arrive after the new card's "focused".
    private var focusedToken: UUID?

    func cardFocusChanged(token: UUID, path: String?, isFocused: Bool) {
        if isFocused {
            guard let path, !path.isEmpty else { return }
            focusedToken = token
            focusedPath = path
        } else if focusedToken == token {
            // Focus moved off the cards (to the sidebar, a button), or the focused card went away:
            // the screen's picture returns.
            focusedToken = nil
            focusedPath = nil
        } else {
            return
        }
        room?.scopeDidChange(self)
    }
}

private struct LuneAmbientScopeKey: EnvironmentKey {
    static let defaultValue: LuneAmbientScope? = nil
}

extension EnvironmentValues {
    /// The enclosing screen's scope, when that screen's wash follows focus.
    var luneAmbientScope: LuneAmbientScope? {
        get { self[LuneAmbientScopeKey.self] }
        set { self[LuneAmbientScopeKey.self] = newValue }
    }
}

// MARK: - Publishing

public extension View {
    /// Lights the room with this screen's picture while the screen is on view.
    ///
    /// - Parameters:
    ///   - path: The screen's main artwork (a detail page's backdrop, the Home hero, the settled
    ///     library preview). `nil` while it loads; see `LuneAmbientFocus` for how that's held.
    ///   - followsFocus: Let focused cards inside the screen (`LunePosterCard`,
    ///     `LuneBackdropCard`, or anything using `luneAmbientFocusSource`) take over while they
    ///     hold focus. Off for title pages, whose own picture should lead.
    ///   - upcoming: The picture the screen is loading and will report next (a hero's new
    ///     backdrop before it appears). The room renders it ahead so it can change in step.
    ///   - immediate: `path` has already settled: the picture on screen (reported by
    ///     `LuneArtworkImage(onShown:)`), or one the screen has debounced itself (the library
    ///     preview). The room takes it at once rather than after `LuneAmbient.focusRest`, and
    ///     changes in step with it.
    func luneAmbientSource(
        _ path: String?,
        upcoming: String? = nil,
        followsFocus: Bool = false,
        immediate: Bool = false
    ) -> some View {
        modifier(LuneAmbientSourceModifier(
            path: path,
            upcoming: upcoming,
            followsFocus: followsFocus,
            immediate: immediate
        ))
    }

    /// Cards inside don't light the room on focus: for a row that already changes the screen's
    /// picture (Home's up-next rows drive the hero), so the room follows that picture, not the card.
    func luneAmbientFocusSourcesIgnored() -> some View {
        environment(\.luneAmbientScope, nil)
    }

    /// Lets this card light the room while it holds focus, inside a screen published with
    /// `luneAmbientSource(_:followsFocus: true)`. Does nothing anywhere else.
    func luneAmbientFocusSource(_ path: String?, isFocused: Bool) -> some View {
        modifier(LuneAmbientFocusSourceModifier(path: path, isFocused: isFocused))
    }
}

private struct LuneAmbientSourceModifier: ViewModifier {
    let path: String?
    let upcoming: String?
    let followsFocus: Bool
    let immediate: Bool

    @Environment(LuneAmbientFocus.self) private var room: LuneAmbientFocus?
    @State private var scope = LuneAmbientScope()

    func body(content: Content) -> some View {
        content
            .environment(\.luneAmbientScope, followsFocus ? scope : nil)
            .onAppear {
                scope.followsFocus = followsFocus
                scope.commitsImmediately = immediate
                scope.screenPath = path
                scope.announcedPath = upcoming
                room?.activate(scope)
            }
            .onDisappear {
                room?.deactivate(scope)
            }
            .onChange(of: path) { _, newPath in
                scope.setScreenPath(newPath)
            }
            .onChange(of: upcoming) { _, newPath in
                scope.setAnnouncedPath(newPath)
            }
    }
}

private struct LuneAmbientFocusSourceModifier: ViewModifier {
    let path: String?
    let isFocused: Bool

    @Environment(\.luneAmbientScope) private var scope
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onChange(of: isFocused) { _, focused in
                scope?.cardFocusChanged(token: token, path: path, isFocused: focused)
            }
            // A card removed while focused (a refreshed Home row) never reports losing focus.
            .onDisappear {
                scope?.cardFocusChanged(token: token, path: path, isFocused: false)
            }
    }
}
