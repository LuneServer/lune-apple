# AGENTS.md — `LuneServer/lune-apple` (Native Apple Clients)

Native Apple clients for Lune: the flagship **tvOS 26+** app and the **iOS / iPadOS 26+** app, built with Swift 6 (`SWIFT_STRICT_CONCURRENCY: complete`), SwiftUI Liquid Glass, AetherEngine (default) + AVKit (fallback), and local Swift Packages (`LuneKit`, `LuneUI`).

---

## Workflow

- **Keep `main` clean; work in branches or isolated worktrees.** Never commit directly to `main`.
- **Parallel work:** Prefer one isolated worktree per task/idea (e.g. T3 Code worktree threads or `git worktree`), branched from `origin/main` as `<type>/<short-topic>`. Delete the worktree and local branch once merged.
- **Hot-spot files:** Avoid running two parallel branches that heavily edit the player views, settings, or `UserPreferences` DTOs at the same time—rebase or sequence those.
- **Cross-repo features:** Land server API/DTO changes in `../lune` `main` first, then build `lune-apple` changes against `main`.
- **Never merge, rebase onto, or push unless the user asks.**
- **Keep this file lean:** Only update `AGENTS.md` when build/test commands, package/target layout, or core invariants change. Do **not** append per-PR changelogs here—put deep subsystem details in [`docs/architecture/tvos.md`](docs/architecture/tvos.md) or [`docs/architecture/ios.md`](docs/architecture/ios.md).

---

## Ecosystem

| Repo | Local Path | Role |
|---|---|---|
| **`LuneServer/lune-apple`** (this repo) | `../lune-apple` | Native Apple clients (tvOS + iOS 26+; `LuneKit`, `LuneUI`, `Apps/LuneTV`, `Apps/LuneiOS`). |
| **`LuneServer/lune`** | `../lune` | Core Go media server (`/api/v1/*`, `/stream/*`, `/openapi.json`) + bundled web client (`web/`). |
| **`LuneServer/lune-brand`** | `../lune-brand` | Source of truth for visual identity (`BRAND.md`), Horizon marks, and design tokens (`tokens.json`). |

---

## Repository Map

```text
lune-apple/
├── project.yml                  # XcodeGen manifest (LuneTV tvOS 26+ and LuneiOS iOS 26+ targets, Swift 6, local packages)
├── Scripts/
│   └── generate_brand_assets.swift  # CoreGraphics/ImageIO generator for tvOS parallax icons, Top Shelf & the iOS icon
├── Packages/
│   ├── LuneKit/                 # Swift 6 networking, OpenAPI DTOs, RFC 8628 + Bearer/Refresh auth, Keychain, artwork cache, playback negotiation
│   └── LuneUI/                  # SwiftUI Liquid Glass design system, LuneColor/LuneFont/LuneSpacing tokens, HorizonMark, cards, scrims, badges
├── Apps/LuneTV/
│   ├── Sources/                 # tvOS app entrypoint, navigation, Home, Libraries, Detail, Search, Requests, Settings, Aether & AVKit players
│   └── Resources/               # Info.plist, Assets.xcassets
├── Apps/LuneiOS/
│   ├── Sources/                 # iPhone / iPad app: tab + sidebar shell, Home, Library, Detail, Search, Settings, touch Aether player (PiP, AirPlay)
│   └── Resources/               # Info.plist, Assets.xcassets (AppIcon, LaunchBackground)
├── Apps/Shared/
│   ├── Sources/                 # Compiled into both apps: AppRouter + typed AppDestination, LuneShellFormat, artwork provider, filter state, Aether helpers (engine holder, track labels, subtitle overlay/style, trickplay store)
│   └── Resources/               # SharedAssets.xcassets (profile icons, TMDB logo)
├── docs/
│   ├── architecture/tvos.md     # Deep tvOS subsystem reference (read on demand)
│   ├── architecture/ios.md      # iOS / iPadOS app reference (read on demand)
│   └── screenshots/             # README screenshots (fictional demo library only)
└── .github/workflows/ci.yml     # LuneKit Swift package test workflow
```

---

## Core Invariants

1. **Swift 6 Strict Concurrency:** All targets and packages compile with `SWIFT_VERSION: 6.0` and `SWIFT_STRICT_CONCURRENCY: complete`.
2. **Cinema-Dark Playback & Brand Rules:** Support Auto / Dark / Light appearance across the app, but **video playback is always cinema-dark**. Monochrome chrome, artwork-first color; Lunar Blue (`#64D2FF` dark / `#0071E3` light) is reserved for restrained telemetry. Poster overlay badges are opt-in via `UserPreferences.poster_badges`.
3. **Dual Playback Engines:** AetherEngine (`7.79.1+`, default) and Apple Native `AVPlayerViewController` (fallback). Explicit `PlayRequest.startPositionMs` always wins over saved resume progress (`0` for Start Over / autoplay, `nil` to resume). Signed `/stream/*` URLs never carry Bearer headers.
4. **Origin-Scoped Auth:** Strip `Authorization` (and `X-Lune-Airlock-Token`) on cross-origin redirects; send the Airlock token only to the paired origin (never on `/_airlock/pair`, stream passes, or to the player); coalesce rotating refresh-token calls; never trigger token refresh on `X-Lune-Profile-Auth-Error` 401 challenges.
5. **Shared Before Copied:** Platform-neutral app code (routing, formatting, playback helpers) lives in `Apps/Shared/Sources`, not duplicated per app; when tvOS and iOS behaviour must differ, branch on `#if os(...)` or per-platform constants (LuneUI sizes), never by forking the logic.
6. **Project Generation:** Edit `project.yml` and regenerate `Lune.xcodeproj` via `xcodegen generate`—never hand-edit `.pbxproj`. Update `THIRD_PARTY_LICENSES.md` when SwiftPM dependencies change.

---

## Build & Verification Commands

```bash
# Fast Swift Package tests (matches .github/workflows/ci.yml)
swift test --package-path Packages/LuneKit

# Generate Xcode project & build LuneTV (use concrete arm64 simulator on Apple Silicon;
# generic/platform=tvOS Simulator links x86_64 where AetherEngine's libdovi lacks symbols)
xcodegen generate
xcodebuild -project Lune.xcodeproj -scheme LuneTV \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' build

# Build LuneiOS (concrete arm64 simulator, same reason as above)
xcodebuild -project Lune.xcodeproj -scheme LuneiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17' build

# Regenerate brand assets (tvOS + iOS icon) & verify the tvOS asset catalog
swift Scripts/generate_brand_assets.swift
xcrun actool --compile /tmp/lune-assets-check \
  --platform appletvos --target-device tv --minimum-deployment-target 26.0 \
  --app-icon AppIcon \
  --output-partial-info-plist /tmp/lune-assets-check/partial.plist \
  Apps/LuneTV/Resources/Assets.xcassets
```

---

## Deep Reference Docs (Read On Demand)

- **Detailed tvOS UI, Liquid Glass, AetherEngine/AVKit, profiles, collections & API contract notes:** [`docs/architecture/tvos.md`](docs/architecture/tvos.md)
- **iOS / iPadOS shell, layout, touch player, PiP / Now Playing and what is shared with tvOS:** [`docs/architecture/ios.md`](docs/architecture/ios.md)
