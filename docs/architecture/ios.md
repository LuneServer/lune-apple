# Lune for iPhone & iPad — Architecture Reference

The `LuneiOS` target (`dev.luneserver.lune.ios`, iOS / iPadOS 26+, iPhone and iPad, no Mac Catalyst) is built from the same packages and rules as the Apple TV app. Read [`tvos.md`](tvos.md) first: the brand, API and playback rules there apply here unchanged. This file covers what is shared, what differs on touch devices, and where.

---

## 1. Code Sharing

| Layer | Location | Notes |
|---|---|---|
| Networking, DTOs, auth, playback negotiation, skip segments, Up Next timing | `Packages/LuneKit` | Unchanged per platform. `AppleTVCapabilities` already picks the `.longFormVideo` audio policy on iOS. |
| Design tokens & components | `Packages/LuneUI` | `LuneFont`, `LuneMetaLine`, `LunePosterBadge`, `LuneRatingBadges` and `LuneAppearance` carry **per-platform constants** (`#if os(tvOS)`): tvOS keeps its exact 10-foot values; iOS uses Dynamic Type styles and smaller badge geometry. Never derive iOS sizes from tvOS ones by ratio. |
| App code used by both apps | `Apps/Shared/Sources` | `AppRouter` (+ typed `AppDestination`, `luneNavigate`), `LuneShellFormat`, `ArtworkLoader+Provider`, `DetailFormatting`, `LibraryFilterState` + `LibraryFilterMenuContent`, `LibraryPreviewModel`, `LibraryGenreChips`, `AetherEngineHolder`, `AetherTrackLabels` / `AetherSubtitleStart`, `AetherSubtitleOverlayView`, `SubtitleOverlayView` (WebVTT, sized per platform), `SubtitleAppearance`, `TrickplayPreviewStore`, `PlayerExternalMetadata`, `MediaStreamLabels`, `ProfileRules`, `RequestsBrowseModel` + `RequestsFormat`, `LibraryBrowseModel`, `TitleListModels`, `HomeFeed`, `AppNotice`, `DetailLoadFailure`, `PlayerClock`, `PlayerLoads`, `UpNextPicture` (backdrop + shrinking picture). |
| Shared assets | `Apps/Shared/Resources/SharedAssets.xcassets` | Profile icons, TMDB logo (universal idiom). |
| iOS-only UI | `Apps/LuneiOS/Sources` | Shell, screens and the touch player below. |

`AppDestination` has `library(LibraryDTO)`, `myList` and `collections` cases so the iPhone Library tab can push them; the tvOS and iPad sidebars show them as tabs instead.

---

## 2. Shell & Navigation

- **Size-class adaptive `TabView(.sidebarAdaptable)`:** iPhone (compact width) gets Home · Library · Search (with Library listing My List, then a `Libraries` section holding every library plus Collections when enabled); iPad (regular width) gets a sidebar matching Apple TV: Home and My List, then a `Libraries` `TabSection` holding every library plus Collections (when enabled), then a `Discover` `TabSection` holding Requests (when `canAccessRequests`), and a `tabViewSidebarFooter` with Settings above the active profile (`AccountToolbarItem` also sits on every tab root so Settings stays reachable when the iPad sidebar is collapsed). Requests joins iPhone's tab bar when `canAccessRequests`. Changing width remaps a tab that no longer exists.
- **Search tab:** `.searchable` sits on the Search tab's `NavigationStack` (not inside it) and the `TabView` uses `.tabViewSearchActivation(.searchTabSelection)`; otherwise iOS shows no search field at all.
- **One `NavigationStack` per tab** with a typed `[AppDestination]` path (`LuneTabNavigationStack`). `luneNavigate` goes back to a destination already in the path instead of stacking a copy (series → episode → series breadcrumb).
- **Refresh:** `libraryRefreshEpoch` keyed `.task(id:)` on every screen; foreground refresh after 5 s, tab switch after 30 s, SSE `eventStream()` events coalesced to 2 s; skipped while playing. Pull-to-refresh on lists.
- **The screen-lit room:** a `LuneAmbientWash` sits behind the `TabView` as on tvOS (see the tvOS reference). There is no focus, so each screen publishes its main picture (`.luneAmbientSource`): Home the hero, title pages their backdrop, the library the iPad preview card's picture as the card shows it (rendered ahead, so the two change together) or the first poster, My List, Search and Collections their first poster. Published pages draw `LuneAmbientBackground()`, which on iOS is an opaque `LuneAmbientWashSlice` (the room, aligned to the window) rather than clear, so a page sliding in during a push never shows the page beneath through it. Sheets and the player sit outside the room.
- **Sheets:** Settings, profile switcher and Apple TV approval are sheets; playback is a `.fullScreenCover` forced dark.
- **Orientation:** portrait + landscape everywhere; on iPhone the player locks landscape (`OrientationLock`) and on dismiss rotates back to the orientation it started from (usually portrait) before reopening every orientation. Detail hero bands use a short artwork ratio at compact height so actions stay on screen in landscape. iPad keeps every orientation.
- **Server address:** a bare address gets `http://` for LAN hosts (IPv4/IPv6 literals, `localhost`, `*.local`, port 5863) and `https://` otherwise (`LuneClient.defaultScheme(forSchemelessAddress:)`, shared with tvOS). An explicit scheme is always kept.
- **Client name:** "Lune iPhone" / "Lune iPad" (`LuneDevice.clientName`) for sessions, profile switches and capability probes.

## 3. Layout

`LuneLayout(horizontalSizeClass)` holds every touch size: poster width 116 / 150, backdrop 270 / 340, insets 16 / 28, adaptive grid minimum 100 / 140. Cards are plain buttons (no focus lift); long-press context menus replace the tvOS long-select actions (remove from Up Next / My List, episode actions).

Home follows the tvOS rules in `Apps/Shared/Sources/Home/HomePage.swift`: Nothing Twice (`HomeRows`: the watchlist and Recently Added shelves leave out what the hero and up-next rows show, an episode matching its series; emptied rows are hidden), and with nothing in progress the hero features an unwatched top-rated film (`HomeFallbackFeature`). The hero's meta line leads with its reason (`Continue watching · …`), then ratings and pills. See `tvos.md` (Nothing Twice on Home).

Artwork bands (Home hero, item / series / collection headers) use `.luneCinemaBand()`, so they stay dark in Light mode; the page below follows the appearance. A title with only a poster shows it upright (`LuneHeroPicture`): centred above the text on iPhone, at the trailing edge on iPad. Primary CTAs are white capsules (`LunePrimaryCTAStyle`); secondary actions are `.glass` buttons inside a `GlassEffectContainer`. Lunar Blue stays limited to telemetry (DUAL AUDIO).

## 4. Library Paging

`LibraryBrowseModel` (shared with the tvOS grid, which uses a 12-card threshold; iOS uses 18) holds the infinite-scroll rules: `prefetchThreshold` cards from the end trigger the next page; `loadGeneration` drops pages from a superseded filter; `loadMore` keeps paging until a page adds a visible card (pages of filtered episodes otherwise stall); a refresh with an unchanged filter key is *soft* and refetches everything that was loaded, including what paging or a letter jump adds meanwhile, so the grid doesn't jump back after playback. Sorted by title, `LetterStrip` stands on the right edge, to tap or slide along (not on a landscape iPhone, which has no room for it); see `tvos.md`. A genre chip row sits above the wall; Shuffle and one Filters menu (`LibraryFilterMenuContent`, shared with tvOS) sit in the toolbar, with removable chips for what the menu has set; anime libraries get an All / Series / Films segmented control. On a regular-width iPad at least 900pt wide with a pointer (a `GCMouse` trackpad or mouse is connected, or a poster has been hovered), `LibraryPreviewCard` stands beside the wall and follows hover through the shared `LibraryPreviewModel` (same rest debounce, lazy synopsis and Play as the tvOS band); with touch alone, and on iPhone, a tap opens the title.

## 5. Player

Settings ▸ Player Engine picks the engine, as on tvOS (`PlayerEnginePreference`, read when playback starts): `LunePlayerView` (AetherEngine, the default) or `NativePlayerView` (Apple Native Player).

**Up Next** works as on Apple TV in both players: the shared `UpNextBackdrop` under the picture, `.upNextPicture(isActive:videoSize:layout:)` on the player surface (before `.ignoresSafeArea()`) and `PlayerUpNextOverlay` on top (details bottom-left, **Play Next in N** with its fill sweep, **Watch Credits** / **Cancel**; it runs the countdown). The card size comes from `UpNextPictureLayout.touch(safeAreaSize:safeArea:)`, measured on the player's root view, so it sits inside the safe area (clear of the Dynamic Island) at about a third of the screen width. The overview is dropped at compact height (iPhone landscape).

### AetherEngine (`LunePlayerView`)

Shares the tvOS lifecycle exactly: explicit start positions win (0 = Start Over / autoplay, nil = resume), sidecar + embedded subtitles with `AetherSubtitleStart`, skip segments via `SkipSegmentTracker` / `AutoSkipPolicy`, Up Next via `UpNextTiming` (the countdown starts the next episode in a new `Task`), progress every 10 s, on pause, on seek, on backgrounding and on teardown; moving on to the next episode (button, countdown or end of file) first marks the outgoing episode `completed`, and the admin stop (`sessionStopped`). `URLError.cancelled` is treated as cancellation, never as an error.

Touch-specific:
- Tap toggles the HUD (auto-hides after 4 s while playing); double-tap a half skips ±10 s.
- Scrubber drag previews trickplay tiles (shared `TrickplayPreviewStore`) and seeks once on release; VoiceOver adjusts in 10 s steps.
- Audio / subtitle / subtitle-style and quality are SwiftUI menus; a style change applies at once and saves to the synced preferences.
- **Picture in Picture** (`PlayerPictureInPicture`): `AVPictureInPictureController(playerLayer: engine.nativePlayerLayer)` on the native route, `engine.softwarePiPSource?.makePictureInPictureController()` on the software route (rebuilt on every source change). `engine.pictureInPictureActive` is set in will-start / did-stop / failed-start. Starts automatically when leaving the app while playing.
- **Now Playing / background:** `AetherEngineHolder` sets `ownsVideoNowPlayingSession`, `ownsVideoNowPlayingCommands`, `ownsSoftwareNowPlaying` and `backgroundPlaybackEnabled` on iOS; the player stages `setNowPlayingInfo` (title, series, episode code) before `load()` and again once details arrive. `UIBackgroundModes` includes `audio`.
- **Audio session:** never activated on the main actor. The engine activates it (`nativeAudioSessionActivationEnabled`), and the holder deactivates on stop.
- AirPlay through `AVRoutePickerView`.
- Info button: `PlayerInfoSheet` (Info / Chapters / Media Info), the iOS version of the tvOS swipe-down panel.
- HUD menus report open / closed through `onPlayerMenuPresence` (their content only exists while open); auto-hide waits while one is open, because hiding the HUD removes the button and closes its menu.

### Apple Native Player (`NativePlayerView`)

`AVPlayerViewController` driven by LuneKit's `PlaybackController`, with the same lifecycle as the tvOS AVKit wrapper (start positions, explicit subtitles Off, auto-skip policy, credits that end the media, Up Next, admin stop, quality reload). iOS has no `transportBarCustomMenuItems`, `contextualActions` or `customInfoViewControllers`, so:
- Info, Audio & Subtitles (with Subtitle Style) and Quality are SwiftUI glass buttons centred in AVKit's top row, clear of its ✕ / PiP (leading) and volume (trailing). A tap recogniser on the player view toggles them with AVKit's controls.
- AVKit's ✕ closes the player: `onDisappear` stops the controller and clears `router.activePlayback`.
- WebVTT cues render in `contentOverlayView`; the skip pill and Up Next details are SwiftUI overlays (AVKit controls are hidden while Up Next shows).
- AVKit seeks the `AVPlayer` directly, so `AVPlayerItem.timeJumpedNotification` calls `handleUserScrub` (tvOS uses the `timeToSeekAfterUserNavigatedFrom` delegate, which iOS lacks).
- PiP, AirPlay and Now Playing come from AVKit (`externalMetadata` via the shared `PlayerExternalMetadata`).

## 6. Settings, Profiles & Requests

The same synced preferences as tvOS (languages, anime Sub/Dub, autoplay, Combine Next Up, auto-skip modes, subtitle style with a live preview, rating sources with the TMDB fallback note, poster badges, streaming quality, Player Engine) plus local Appearance. **Sign In an Apple TV** first looks the TV's pairing code up (`POST /api/v1/auth/device/lookup`, `LuneClient.lookupDevice`) and shows the device's name, address and request time, with a warning when it is not on the phone's network, then approves (`POST /api/v1/auth/device/approve`, `LuneClient.approveDevice`) or denies it (`/deny`, `LuneClient.denyDevice`). Servers without `SystemInfo.deviceApprovalLookup` get the old direct approval. The server normalises case and dashes. Profile switching follows `effectiveSwitchRequirement` and `profileAuthChallenge` (profile PIN, owner PIN or owner password).

**Lune Airlock** works as on tvOS (see `tvos.md` §5): the same `AirlockPairingView` / `AirlockPendingApprovalView` flow in `OnboardingViews.swift`, and the Server section shows the paired status and **Forget This Server**. On servers running Airlock (`GET /api/v1/airlock/status`), Devices adds **Pair a Device** (`AirlockPairDeviceView`), which opens a short-lived code (`POST /api/v1/airlock/pair`) with a countdown: the TV types it once to pair with Airlock and sign in to this account.

**Change password** (not for kids and household profiles, which have none) says before saving that other devices are signed out; this one stays signed in. The password is never logged or kept.

Media Requests (Discover with filters, TMDB search, My / All requests, To approve for admins, request and cancel) shares `RequestsBrowseModel` with tvOS. Household profiles: the switcher can add profiles (`CreateProfileView`, limits and ratings from `ProfileRules`) and customise the avatar.

