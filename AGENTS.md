# AGENTS.md — `LuneServer/lune-apple` (Native Apple Clients)

This document describes the architecture, conventions, Liquid Glass design invariants, and build workflow for **Lune Apple** (`github.com/LuneServer/lune-apple`), starting with the flagship native Apple TV (**tvOS 26+**) client.

> **Branch Workflow (keep it simple):**
> - **One task at a time, in this checkout.** Work in the repo's own folder (`../lune`, `../lune-web`, `../lune-brand`, `../lune-apple`). Start with `git status`: if the tree is clean and its branch is already merged into `main`, switch back to `main`; if it has uncommitted changes or an unmerged branch, stop and ask what to do with them (don't stash, switch away from, or build on another task's work). Then fetch, fast-forward `main` (or start from the freshly fetched `origin/main` if it can't), and `git switch -c <type>/<short-topic> main`. Never commit directly to `main`.
> - **Land before you branch.** Branches are short-lived and cover one concern. Once the user merges (or drops) a branch, switch back to `main` and delete it before starting the next task. Don't open a second branch that touches the same area while one is still open.
> - **No worktrees unless the user asks for parallel work.** When they do, use the Claude app's own worktree option (`.claude/worktrees/`), not hand-made `../lune-worktrees/` folders, and only for work that shares no files with anything else in flight. The player, settings, `UserPreferences`/preferences DTOs and `lune-web`'s `src/lib/api.ts` are hot spots: changes there run one after another, never in parallel. Remove the worktree and its branch once the work lands.
> - **Cross-repo features land server-first.** Make the `lune` change (endpoint, DTO) on its branch and get it merged to `main` before building the `lune-web` / `lune-apple` / `lune-brand` side against `main`, using the same branch name in each repo. Don't create combined or integration test branches: `main` is what gets tested on devices.
> - Do not merge, rebase onto, or push unless the user asks.

> **Mandatory Maintenance Rule:** Whenever you implement new functionality or change existing architecture (Swift packages, targets, views, API DTOs, playback behavior, Liquid Glass components, brand assets, `project.yml`, or build tooling), **you must update this `AGENTS.md` in the same change**. If you rely on new backend endpoints in `lune` or brand token changes in `lune-brand`, verify those sibling repos and their `AGENTS.md` files stay aligned.

---

## 1. Lune Platform Ecosystem

| Repo | Local Path | Role |
|---|---|---|
| **`LuneServer/lune-apple`** (this repo) | `../lune-apple` | Native Apple clients (tvOS 26+ first; future iOS/iPadOS/visionOS) built with Swift 6, SwiftUI Liquid Glass, `AVKit`, and shared Swift Packages (`LuneKit`, `LuneUI`). |
| **`LuneServer/lune`** | `../lune` | Core Go media server exposing `/api/v1/*`, `/stream/*`, `/healthz`, `/openapi.json`, RFC 8628 device pairing, Bearer + rotating refresh token auth, and signed Direct Play / HLS streaming. |
| **`LuneServer/lune-web`** | `../lune-web` | Official React 19 + TypeScript + Vite + Tailwind CSS v4 web client and admin console (reference for feature parity and UX semantics). |
| **`LuneServer/lune-brand`** | `../lune-brand` | Source of truth for visual identity (`BRAND.md`), Horizon SVG/PNG marks, and design tokens (`tokens.css`, `tokens.json`). |

---

## 2. Technology Stack & Tooling

- **Language & Concurrency:** Swift 6.0 with strict concurrency (`SWIFT_STRICT_CONCURRENCY: complete`)
- **UI Framework:** SwiftUI on **tvOS 26.0+** with native Liquid Glass (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`, `.buttonStyle(.glassProminent)`, `.backgroundExtensionEffect()`, `.scrollEdgeEffectStyle(.soft, for: .top)`, `.tabViewStyle(.sidebarAdaptable)`)
- **Video Playback:** Dual-engine playback selectable in Settings (`PlayerEnginePreference`):
  - **AetherEngine (default):** `AetherEngine` (`7.76.0+`, SwiftPM) using FFmpeg demuxing + VideoToolbox/`libavcodec`/`dav1d` + `AVSampleBufferDisplayLayer`/`AVPlayer` for true MKV/WebM/TS/MP4 Direct Play, Hi10P (10-bit H.264) anime decode, HDR10/HDR10+/Dolby Vision display switching, E-AC-3 Atmos passthrough, styled ASS (`libass`) & PGS/DVB/DVD bitmap subtitles (`AetherSubtitleOverlayView`), and a custom tvOS 26 Liquid Glass HUD (`AetherPlayerView`) laid out like AVKit: title + Skip/Audio/Subtitles/Quality actions (non-blinking UIKit `UIMenu` pickers) above a focusable scrubber with a paused trickplay scrub preview, with a swipe-down Info / Chapters / Media Info panel that reuses the native player's `PlayerInfoTabView`, `PlayerChaptersTabView` and `PlayerMediaInfoTabView`. The HUD shows no playback-mode (Direct Play / Transcode) telemetry and no persistent HDR/Dolby Vision badge; those live in the Media Info tab. While the scrubber is focused, borderless `PlayerFormatPill` Liquid Glass capsules (resolution, HDR format, Atmos/channels, CC/SDH) appear under the title like AVKit's content badges; do not add a hairline stroke over their `glassEffect`. Track menus label by language first (codec-only container names like `PGS`/`SRT` are dropped in favour of the language), then flags (Forced, SDH, Commentary) and format.
  - **Apple Native Player (fallback):** Native `AVPlayerViewController` (`AVKit`) with `AVAudioSession` multichannel/Dolby Atmos setup, hardware HDR10 / Dolby Vision / Match Frame Rate, progressive WebVTT subtitle streaming hosted in `contentOverlayView`, `contextualActions` for Skip Intro/Recap/Credits/Preview (plus a **Watch** action while an auto-skip countdown runs), `transportBarCustomMenuItems` for Audio/Subtitles/Quality, and compact Liquid Glass `customInfoViewControllers` (Info, Chapters with 16:9 chapter still thumbnails via `ChapterInfo.thumbnail_url`, Media Info).
- **Project Generation:** XcodeGen (`project.yml` -> `Lune.xcodeproj`) linking local Swift Packages
- **Brand Assets:** CoreGraphics + ImageIO generator (`Scripts/generate_brand_assets.swift`) producing layered 3-layer parallax `.imagestack` icons and Top Shelf banners

---

## 3. Repository Layout

```text
lune-apple/
├── AGENTS.md                           # Architecture, invariants & maintenance rules (this file)
├── README.md                           # Project overview and build instructions
├── project.yml                         # XcodeGen manifest (LuneTV target, tvOS 26+, Swift 6, local packages)
├── .gitignore                          # Xcode / SwiftPM / macOS ignores
├── Scripts/
│   └── generate_brand_assets.swift     # Zero-dependency CoreGraphics/ImageIO generator for tvOS parallax icons & Top Shelf
├── Packages/
│   ├── LuneKit/                        # Shared Swift 6 networking, OpenAPI DTOs, RFC 8628 + Bearer/Refresh auth, Keychain store, artwork cache, playback negotiation
│   └── LuneUI/                         # Shared SwiftUI Liquid Glass design system, LuneColor/LuneFont/LuneSpacing tokens, HorizonMark, cards, scrims, badges
└── Apps/
    └── LuneTV/
        ├── Sources/                    # tvOS app entrypoint, navigation, Home, Libraries, Detail, Search, Requests, Settings, AVPlayerViewController player
        └── Resources/
            ├── Info.plist              # Bundle metadata, UIUserInterfaceStyle=Automatic, NSAppTransportSecurity (local LAN/Tailscale HTTP)
            └── Assets.xcassets/
                ├── Contents.json
                └── AppIcon.brandassets/
                    ├── Contents.json
                    ├── App Icon.imagestack/              # 400x240 @1x & 800x480 @2x (Front, Middle, Back)
                    ├── App Icon - App Store.imagestack/  # 1280x768 @1x (Front, Middle, Back)
                    ├── Top Shelf Image.imageset/         # 1920x720 @1x & 3840x1440 @2x
                    └── Top Shelf Image Wide.imageset/    # 2320x720 @1x & 4640x1440 @2x
```

---

## 4. Visual Design, Brand & Liquid Glass Invariants

Follow `../lune-brand/BRAND.md` strictly:
- **Appearance (System / Light / Dark):** Mirrors lune-web's `ThemePreference`. `LuneAppearance` (`LuneUI/Tokens/LuneAppearance.swift`) is stored per device in `UserDefaults` (`lune_tv_appearance`, default `.system` = "Match Apple TV") and picked in Settings ▸ Display ▸ Appearance. `LuneTVApp` applies it via `LuneAppearance.apply()` (window `overrideUserInterfaceStyle`, `.unspecified` for system) instead of `preferredColorScheme`, which does not reliably revert to the system style. `Info.plist` uses `UIUserInterfaceStyle = Automatic`. Dark canvas is neutral Obsidian (`#09090B`), surfaces Graphite (`#141417`) and Charcoal (`#1E1E22`), hairlines `#2C2C31`; light values come from lune-web `tokens.css` `[data-theme="light"]` (`#F5F5F7` / `#FFFFFF` / `#E8E8ED` / `#D2D2D7`, ink `#1D1D1F`, telemetry `#0071E3`).
- **Adaptive vs. Fixed Tokens:** `LuneColor` structural, ink, status, `tone`, `inkStrong`, and Horizon-mark tokens are adaptive (`UIColor` dynamic providers resolved from the SwiftUI color scheme) — never hardcode `Color.white.opacity(...)` for chrome on the canvas; use `LuneColor.tone.opacity(...)`. `accent` (`#FFFFFF`), `onAccent` (`#09090B`), and `dangerOnLight` are fixed: use them on artwork, scrims, the player, and the bright focused white platter (focused label ink is `onAccent`, never `canvas`). Focused card titles use `inkStrong`.
- **Light-Mode Form Ink:** In Light mode the tvOS `Form` row default label style dims to the same grey as a `confirmationDialog` backdrop, so labels vanish behind the dialog. `SettingsView` pins `LuneColor.ink` on the form only when `colorScheme == .light` (`LightModeFormInk`) and gives section headers/footers explicit `LuneColor.inkSecondary` (the `.secondary` style renders near-black on the Dark canvas and only brightens under dialog dimming); don't pin ink in Dark, where the system style flips labels to black on the white focus platter.
- **No `Section` Header/Footer Slots in tvOS Forms:** tvOS hides a grouped `Form`'s `Section { } header:/footer:` while focus is outside the form (e.g. in the `.sidebarAdaptable` tab bar) and fades it in when focus enters, so headers "pop up". `SettingsView` draws them as plain, non-focusable rows (`SettingsSectionHeader` / `SettingsSectionFooter`: clear row background, bottom-aligned in the minimum row height). Don't set `defaultMinListRowHeight` on the form to tighten them — it shrinks every focusable row too.
- **Playback Is Always Cinema-Dark:** The `fullScreenCover` hosting `LunePlayerView` applies `.preferredColorScheme(.dark)` (like lune-web's `TheaterPlayer`), so both AetherEngine and `AVPlayerViewController` stay dark in Light mode.
- **Monochrome Chrome, Artwork-First Color:** Primary CTAs use Pure White (`#FFFFFF`) via `.buttonStyle(.glassProminent).tint(.white)` with Obsidian (`#09090B`) ink for AAA contrast. Lunar Blue (`#64D2FF`) is reserved strictly for restrained telemetry (`DUAL`, series eyebrows, watched progress counts, live status).
- **Typography:** Native SF Pro Display / SF Pro Text (`.system(...)`) exclusively, with `.monospacedDigit()` (tvOS equivalent of `tabular-nums`) on all years, durations, episode codes, counts, bitrates, pairing codes, and timecodes.
- **Poster Badges Opt-In Only:** Default to **no** poster overlay badges, honoring `UserPreferences.poster_badges` (`resolution`, `hdr`, `dual_audio`, `seasons`, `rating`).
- **Horizon Mark Hygiene:** Maintain `>= 25%` clearspace on all sides; never rotate, add glow drop-shadows behind the wordmark, or combine with play/film-strip icons.
- **Layered Parallax App Icon:**
  - **Back:** Opaque RGB diagonal Obsidian gradient (`#1C1C20` -> `#111114` -> `#09090B`), no alpha channel.
  - **Middle:** Transparent RGBA with soft radial lunar glow + 3 tapering Horizon reflection bars (`0.90`, `0.55`, `0.28`).
  - **Front:** Transparent RGBA with rising Lunar Silver-to-White semi-circle moon.
- **tvOS 26+ Compiler & Layout Guardrails:**
  - Do **not** use `.tabBarMinimizeBehavior(.onScrollDown / .onScrollUp / .never)` (unavailable on tvOS).
  - Do **not** use closure-based `CustomHoverEffect` / `hoverEffect(_:in:isEnabled:)` (unavailable on tvOS); use `.buttonStyle(.card)` and `.hoverEffect(.lift)`.
  - Do **not** use `AVPlayerViewController.contextualActionsInfoView` or `contextualActionsPreviewImage` (visionOS only); use `contextualActions: [UIAction]`.
  - Do **not** use `AVAudioSession.RouteSharingPolicy.longFormVideo` on tvOS (unavailable on tvOS); use `setCategory(.playback, mode: .moviePlayback)` on tvOS and guard `.longFormVideo` with `#if os(iOS)`.
  - Never call `AVAudioSession.setActive(_:)` on the main actor: it blocks on the system audio server (hundreds of ms while an HDMI/eARC/AirPlay route renegotiates). `AppleTVCapabilities.configureAudioSessionForPlayback()` is `nonisolated async` and does category + activation + preferred-channel setup on a detached task, returning the post-activation `maximumOutputNumberOfChannels`; `probe(...)` / `probeForAether(...)` are therefore `async` and must be `await`ed.
  - Mark `AVPlayerViewControllerDelegate` methods `nonisolated` on `@MainActor` coordinators (bridging via `MainActor.assumeIsolated`) under Swift 6 strict concurrency.
  - **Uniform info-panel height:** the swipe-down Info / Chapters / Media Info panel keeps one height across tabs (the tallest available tab, normally Info), with shorter tabs top-aligned, so it never resizes as focus moves left/right. Aether: `infoTabHeight(_:)` / `infoPanelContentHeight`; native: every `customInfoViewControllers` entry gets the same `preferredContentSize` height. Change a tab's natural height in those helpers, not on the tab alone. Chapter still cards are 384×216 pt (`PlayerChaptersTabView.thumbnailCardSize` / `thumbnailTabHeight`, shared by both engines, 36 pt apart like the Home / Search shelves and the media page's Chapters row, so a focused card never touches its neighbours); Lune's chapter stills are 480 px wide, so they upscale ~1.6× on 4K.
  - Host `SubtitleOverlayView` inside `AVPlayerViewController.contentOverlayView` (not a sibling `ZStack`) so subtitles layer cleanly beneath the transport bar and info panels, and give `customInfoViewControllers` `.clear` backgrounds with compact `preferredContentSize`.
  - `AetherSubtitleOverlayView` places `\pos` cues by measuring the caption box and putting its numpad anchor (`\an1`–`\an9`) on the point. Cap caption width with `SubtitleWidthCap` (it proposes at most the cap and keeps the text's own width), never `.frame(maxWidth:)`: that frame expands to the offered width, so every box measured ~1440 pt and left/right-anchored signs (e.g. a right-aligned anime episode title card) were drawn ~720 pt away from their anchor. When `SubtitleTextGrouper` joins a sign split across several `\pos` events, `joinedPlacement` keeps the side the events share: it estimates the text's left/right edges from the glyph-width model and anchors a left-aligned sign at its left edge, a right-aligned one at its right edge, and a stacked sign at its top or bottom line (mixed anchors centre). `\pos` cues are typeset signs, so they draw boxless with an outline whatever the user's Background / Outline choice (size and colour still apply); unpositioned dialogue keeps the full `SubtitleStyle`. AetherEngine exposes neither the script's PlayRes nor style font sizes (only `\fs` overrides, in play-res units), so signs can't be sized to the script yet.
  - Hide the `.sidebarAdaptable` tab bar on pushed detail/discover/recent destinations with `.toolbar(.hidden, for: .tabBar)` for full 1920pt width, and anchor `LuneArtworkImage` to `.top` inside a clipped overlay so `.fill` artwork never crops heads or expands container width. When pushing from the `.searchable` Search tab root (`LuneTabNavigationStack` with `isSearchTab: true` and `path.isEmpty`), disable the push animation (`Transaction.disablesAnimations = true`) and keep `SearchView`'s genre grid on fixed-width columns (`GridItem(.fixed(300), spacing: 24)`) so hiding `.tabBar` does not visibly widen the search bar divider line and genre pills during the crossfade.
  - **A tab's root page must never be wider than the safe area (1760pt).** If it is, the `.sidebarAdaptable` TabView widens and shifts that tab's content container, and every page pushed in the tab (item/series detail) inherits the shifted frame: a ~130pt strip on the left with the whole page moved right. The 6-column poster grids on tab roots (`LibraryBrowseView`, `MyListView`) therefore use `LuneSpacing.tabRootGridInset` (30pt inside the safe area: 6 × 250 + 5 × 40 + 2 × 30 = 1760), not an 80pt inset (1860pt), and `LibraryFilterBar` / the My List tab bar use the same inset so they line up with the grid. Pages pushed with the tab bar hidden (`RecentLibraryView`, `DiscoverView`, details) are not tab roots.
  - `LibraryBrowseView` pages automatically (infinite scroll): each grid card's `.onAppear` calls `loadMore()` once it is within `prefetchThreshold` (two rows) of the end, and the footer is a non-focusable `ProgressView`. Do not reintroduce a focusable "Load More" button that disables or removes itself while focused: tvOS drops focus and the remote appears frozen. `loadMore()` keeps fetching until a page adds a visible card (pages of filtered-out episodes would otherwise stall), and `loadGeneration` discards in-flight pages after a filter/sort `reload()`. `LibraryFilterBar` offers Sort, Anime scope, Genre, Rating, Year, Watched and Favorites only; there are deliberately no 4K / HDR / Dual Audio quick toggles (the `LibraryFacets` and query DTO fields remain to mirror the server API). `reload()` fetches favorites, series and the first items page concurrently (`async let`). A refresh with an unchanged library + filter key (the `libraryRefreshEpoch` bump after playback) is *soft*: it refetches `max(pageSize, loaded count)` items (capped at the server's `limit` max of 200) so the grid keeps its depth and the focused card survives; never reset a deep grid back to one page on an epoch refresh.
  - Home hero follows focus: focusing a Continue Watching / Next Up card (`LuneBackdropCard(onFocusChange:)`) sets `focusedUpNextKey`, and after a ~220 ms debounce `featuredUpNextKey` cross-fades the hero to that item. The choice stays when focus leaves the row, so the hero's Resume plays the last card hovered. If the featured item disappears, the hero falls back to the first one. `HeroBannerView` is a fixed 680pt banner, and the up-next rows are ordinary `MediaShelfView`s below it, so vertical scrolling is left entirely to the focus engine. Don't add programmatic `scrollTo` / `ScrollPosition` for these rows: it fights the focus engine's own scroll, and every small upward scroll re-reveals the collapsed `.sidebarAdaptable` "Home" header and shifts the layout. On launch, `SignedInShellView` sets `isHomeContentFocused` so focus starts on the hero CTA rather than in the sidebar. A card losing focus clears `focusedUpNextKey` (when it still holds that card's key), which cancels a pending debounced swap: pressing up to the hero within the 220 ms window must not cross-fade the hero under the user as focus lands on its buttons (that was the visible "stutter"). Swaps are cheap from the RAM cache, so don't add hero backdrop preloading; it measured no benefit. The swap itself is not wrapped in `withAnimation`: hero text changes instantly and only the backdrop cross-fades, so a fade still running as focus moves up never shows two ghosted titles.
  - `LuneArtworkImage` gives each decoded `UIImage` its own identity (`.id(ObjectIdentifier(image))` + `.transition(.opacity)`), so new art is inserted at opacity 0 and cross-fades over the previous image or the placeholder. Never insert it at full opacity and then animate (that flashes). A first load served straight from cache (<50 ms) shows without animation.
  - `AetherPlayerSurface` is not focusable, and SwiftUI only delivers `.onMoveCommand` / `.onPlayPauseCommand` / select taps while a descendant holds focus. `AetherPlayerView` therefore keeps a full-screen `Color.clear` remote-catcher layer (`.focusable(!isHUDVisible, interactions: .activate)`, `.focusEffectDisabled()`, `HUDFocusTarget.surface`) and `restoreFocus()` hands `hudFocus` between `.surface`/`.skipChapter` (HUD hidden), `.timeline` (HUD shown) and `.infoTab(_)` (panel open) whenever those states change. While playing, left/right *clicks* skip ±10 s via `skip(by:)`, which stacks presses on `pendingSeekTarget` so repeated presses keep advancing; never move default HUD focus onto a button row, or left/right become focus navigation instead of skips. Never leave the hidden-HUD state without a focusable target, or the Siri Remote goes dead except for Menu.
  - **Clicks vs. swipes (Infuse-style):** `.onMoveCommand` fires for clickpad-ring arrow presses and touch-surface swipes alike, so `RemoteInputObserver` (`Player/AetherScrubbing.swift`) adds two window-level recognisers that never cancel or delay input: a `UIPanGestureRecognizer` on indirect touches and an `ArrowPressObserver` that timestamps arrow presses and then fails. A move is a click if an arrow press began in the last 350 ms (or if there was no touch activity, so a missing observer degrades to the old always-skip behaviour). Horizontal swipes never seek while playing; they only reveal the HUD.
  - **Paused scrub preview:** paused with `.timeline` focused, a horizontal pan (or a click, ±10 s) sets `scrubTarget` and the engine is *not* seeked: the paused frame stays while `TrickplayScrubPreview` shows the trickplay tile + target timecode (and offset) above the playhead, the title/actions row fades out, and a marker shows the original position. Select or Play/Pause commits (seek, then play); Menu cancels and stays on the paused frame. Scrub gain is velocity-accelerated (`scrubSecondsPerPoint`: a slow full swipe ≈ 12 % of runtime, min 90 s, up to 5× for fast swipes). `TrickplayPreviewStore` fetches `PlaybackPlan.trickplay` sheets through `luneArtworkFetcher` (Bearer auth + disk cache), decodes them full-size off the main actor (never downsample a sprite sheet), keeps at most 3 decoded, and crops tiles with `CGImage.cropping(to:)`. Without trickplay sheets only the timecode bubble shows.

---

## 5. API & Networking Contract

- **Zero Invented Fields:** All DTOs in `Packages/LuneKit` must match `../lune/internal/api/` and `/openapi.json` verbatim.
- **Self-Hosted LAN & Tailscale Support:** `Info.plist` enables `NSAllowsLocalNetworking` and `NSAllowsArbitraryLoads` so users can connect seamlessly to local HTTP Lune servers (`:5863`), reverse proxies, or Tailscale hosts out of the box.
- **Authentication:** Primary Apple TV sign-in uses RFC 8628 device pairing (`POST /api/v1/auth/device` + `POST /api/v1/auth/device/token`), with username/password + TOTP 2FA fallback. Tokens persist securely in Keychain and refresh automatically via `POST /api/v1/auth/refresh`.
- **Artwork Pipeline (performance invariant):** `LuneArtworkImage` gets decoded bitmaps from `Environment(\.luneArtworkProvider)` (`LuneArtworkProviding`, implemented by `LuneKit.ArtworkLoader` via `Apps/LuneTV/Sources/Navigation/ArtworkLoader+Provider.swift` and injected in `LuneTVApp`). Images are downsampled with ImageIO to the view's laid-out pixel size (`onGeometryChange` × `displayScale`, bucketed to 64 px; cover for `.fill`, fit for `.fit`, never upscaled) and force-decoded off the main thread, so full-resolution JPEGs are never inflated lazily by the render loop. `ArtworkLoader` keeps a RAM `NSCache` of decoded `CGImage`s (read synchronously in `body` so recycled cards and revisited screens draw on their first frame) plus a SHA-256 disk cache of encoded bytes (no `URLCache` copy; pruned at most every 48 writes). Disk I/O, network and decode run off the actor, which only guards in-flight maps. The display behaviour stays: image identity is `ObjectIdentifier(CGImage)` with `.transition(.opacity)` cross-fades, the previous image stays up while the next loads, and an instant first load skips the fade. `luneArtworkFetcher` (raw bytes) remains the fallback for UIKit-hosted player panels and is downsampled the same way. Never reintroduce `UIImage(data:)` for artwork. Before the first layout pass a view's size is unknown, so fixed-frame artwork that must appear without a placeholder flash passes `knownSize:` (the player Info tab poster does, and both players warm it via `PlayerInfoTabView.warmPoster` when the item detail arrives). `UIHostingController`s don't inherit the SwiftUI environment: inject `luneArtworkProvider` alongside `luneArtworkFetcher` (as `LunePlayerViewController` does) or those views lose the RAM cache.
- **Client Decoding:** `LuneClient` decodes JSON responses in a `@concurrent nonisolated` helper on the shared `JSONDecoder`, not on the actor, so parallel Home/library requests don't serialize on decode; response types passed to `send` must be `Sendable`. `LuneDateCoding` reuses static `ISO8601FormatStyle`s.
- **QR Codes:** `QRCodeGenerator` is `@MainActor`, memoizes per payload, and shares one `CIContext`; it's called from bodies that re-render every second (pairing countdown).
- **Synced Subtitle Style:** `UserPreferences.subtitleStyle` (`SubtitleStyle`, `subtitle_style`: size `small|medium|large`, colour `white|yellow|cyan|green|magenta`, `background`, `outline`) mirrors `lune` and lune-web. It is nil until first saved (render `effectiveSubtitleStyle`, i.e. `SubtitleStyle.default` = medium / white / box on / outline off, the original look), is only encoded when set, and the server keeps the stored value when a PATCH omits it; unknown values decode to the defaults. `Player/SubtitleAppearance.swift` maps it for both engines (`fontScale` 0.8 / 1 / 1.25 on the 40 pt cue size, lune-web's colour swatches with white = `LuneColor.accent`, `subtitleGlyphEffects` outline + drop shadow, `subtitleBox`), used by `SubtitleOverlayView` (native, passed through `PlayerSubtitleOverlayHost` because the `contentOverlayView` hosting controller has no environment) and `AetherSubtitleOverlayView` (ASS sizes scale too; legible source colours are kept, others use the style colour). Bitmap subtitles are not restyled. It is set in Settings ▸ Subtitle Style (live sample row) and in both players' Subtitles menu (`subtitleStyleMenu`: Size / Colour / Background / Outline), which applies at once via a local `pickedSubtitleStyle` and saves with `AuthSession.saveSubtitleStyle`.
- **Trickplay:** `PlaybackPlan.trickplay` (`TrickplayInfo`) mirrors `metadata.TrickplayInfo` in `lune` (`format`, `timestamps_ms`, `interval_ms`, `thumb_width`/`thumb_height`, `columns`/`rows`, `thumb_count`, `sheet_urls`); `tileIndex(atMS:)` matches lune-web's `trickplayTileIndex`. Sheet URLs (`/api/v1/items/{id}/trickplay/{sheet}`) require Bearer auth.
- **Skip Segments & Auto-Skip:** Skip buttons come from `PlaybackPlan.segments` (`SkipSegment`: `kind` `intro`/`recap`/`outro`/`preview`, `start_ms`, `end_ms`, `source` `chapter`/`introdb`), which `lune` builds from container chapters plus IntroDB community timestamps; when a server omits `segments`, the plan decodes the skippable chapters instead (`SkipSegment.fromChapters`). Both engines share `SkipSegmentTracker` + `AutoSkipPolicy` (`LuneKit/Playback/SkipSegments.swift`): `PlaybackController.skipState` drives the native player's `contextualActions`, and `AetherPlayerView` keeps its own tracker in `@State`, updated on every `currentTime` change. The synced preferences `auto_skip_intro` / `auto_skip_recap` / `auto_skip_credits` (`AutoSkipMode`: `off` / `countdown` / `instant`; defaults countdown / countdown / off; picked in Settings ▸ Skip Intros & Credits) decide whether a segment just shows the button, skips at once, or counts down `SkipSegmentTracker.countdownSeconds` (5) on the **playhead**, so pausing pauses it and seeking backwards within the segment restarts it. The pill reads "Skipping Intro in 3"; select skips now, and Menu (Aether) or the **Watch** action (native) cancels. A segment auto-skips at most once per playback (once skipped or cancelled it only shows the button, including after seeking back into it), and never with under 2 s of it left. Credits (`outro`/`preview`) only auto-skip for episodes. Credits that run to within 3 s of the end (`SkipState.endsPlayback`) only auto-skip when a next episode exists and Autoplay Next Episode is on; skipping them plays the next episode (or seeks to the end, so the `.ended` handler finishes). While the Up Next card shows for those credits, it replaces the pill and shows the 5 s credits countdown instead of its own 10 s one; dismissing it cancels the auto-skip. Movie credits are never skipped automatically. `UserPreferences` also round-trips `show_chapter_markers`, because a preferences PATCH replaces the whole object.
- **Signed Streaming:** Playback negotiates via `POST /api/v1/items/{id}/playback` with Apple TV 4K `ClientCapabilities` (`h264`, `hevc`, `av1`, `mp4`/`mov`, `aac`/`ac3`/`eac3`/`flac`, HDR10, Dolby Vision, surround channels) and plays signed `/stream/*` URLs without sending Bearer tokens on media requests.
- **Playback Mode Wording:** `PlaybackPlan.modeLabel` gives the mode (Direct Play / Direct Stream / Transcode, as in lune-web). Per-stream rows say **Original** / **Original (remuxed)** / **Transcoded** from `video_copy` / `audio_copy`, never "Copy" or "Direct Copy", in the player's Media Info tab, the pre-play `MediaInfoSheet` and lune-web's stats overlay. The player tab hides those rows for Direct Play; the sheet shows Original for both.
- **Explicit Start Positions:** `PlayRequest.startPositionMs` is sent to the server as `start_position_ms` by both engines (Aether included, not only on quality changes) and always wins over saved progress: Start Over and next-episode autoplay pass `0`, chapters their start, and only `nil` lets the server resume from `resume_position_ms`. Aether treats an explicit start under 1 s as "play from the top" and must never fall back to `PlaybackPlan.resumePositionMS` for it.

---

## 6. Build & Verification Commands

Regenerate layered tvOS App Icon and Top Shelf PNGs from `lune-brand` geometry:

```bash
swift Scripts/generate_brand_assets.swift
```

Verify the asset catalog compiles cleanly for tvOS:

```bash
xcrun actool --compile /tmp/lune-assets-check \
  --platform appletvos --target-device tv --minimum-deployment-target 26.0 \
  --app-icon AppIcon \
  --output-partial-info-plist /tmp/lune-assets-check/partial.plist \
  Apps/LuneTV/Resources/Assets.xcassets
```

Generate the Xcode project and build `LuneTV` for tvOS Simulator:

```bash
xcodegen generate
xcodebuild -project Lune.xcodeproj -scheme LuneTV \
  -destination 'generic/platform=tvOS Simulator' build
```

The generic destination also links x86_64, where AetherEngine's `libdovi` symbols (`_dovi_*`) are missing and the link fails. On Apple silicon, build against a concrete arm64 simulator instead (`-destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)'`).

Run Swift Package tests / builds directly:

```bash
swift test --package-path Packages/LuneKit
xcodebuild -scheme LuneUI -destination 'generic/platform=tvOS Simulator' build
```
