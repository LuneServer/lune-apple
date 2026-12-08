<div align="center">
  <br />
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/LuneServer/lune-brand/main/svg/lune-lockup-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/LuneServer/lune-brand/main/svg/lune-lockup-light.svg" />
    <img src="https://raw.githubusercontent.com/LuneServer/lune-brand/main/svg/lune-lockup-dark.svg" alt="Lune" width="216" />
  </picture>

  <p><strong>Lune for Apple TV, iPhone and iPad</strong></p>
  <p>Native tvOS and iOS clients for your Lune media server, built in SwiftUI with Liquid Glass.</p>

  <p>
    <a href="https://developer.apple.com/tvos/"><img src="https://img.shields.io/badge/tvOS-26%2B-F5F5F7?style=flat-square&logo=apple&logoColor=F5F5F7&labelColor=09090B" alt="tvOS 26+" height="20" /></a>
    <a href="https://developer.apple.com/ios/"><img src="https://img.shields.io/badge/iOS_%26_iPadOS-26%2B-F5F5F7?style=flat-square&logo=apple&logoColor=F5F5F7&labelColor=09090B" alt="iOS and iPadOS 26+" height="20" /></a>
    <a href="https://www.swift.org/"><img src="https://img.shields.io/badge/Swift-6_Strict_Concurrency-F05138?style=flat-square&logo=swift&logoColor=F5F5F7&labelColor=09090B" alt="Swift 6" height="20" /></a>
    <a href="https://developer.apple.com/xcode/swiftui/"><img src="https://img.shields.io/badge/SwiftUI-Liquid_Glass-64D2FF?style=flat-square&labelColor=09090B" alt="SwiftUI Liquid Glass" height="20" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-F5F5F7?style=flat-square&labelColor=09090B" alt="AGPL-3.0 License" height="20" /></a>
  </p>

  <p>
    <a href="https://github.com/LuneServer/lune"><strong>Lune Server</strong></a> ·
    <a href="https://github.com/LuneServer/lune-web"><strong>Web Client</strong></a> ·
    <a href="https://github.com/LuneServer/lune-brand"><strong>Brand &amp; Tokens</strong></a> ·
    <a href="https://github.com/LuneServer/lune-apple/issues"><strong>Issues</strong></a>
  </p>
</div>

---

<p align="center">
  <a href="docs/screenshots/home.jpg"><img src="docs/screenshots/home.jpg" alt="Lune on Apple TV: Home with Continue Watching" width="100%" /></a>
  <br />
  <sub><strong>Home</strong>: the hero follows focus across Continue Watching and Next Up, showing the time left on each item.</sub>
</p>

## Screenshots

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="docs/screenshots/series.jpg"><img src="docs/screenshots/series.jpg" alt="Series page" width="100%" /></a>
      <br />
      <sub><strong>Series</strong>: full-bleed backdrop, seasons, episodes, My List, Favourite and Mark Season Watched</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="docs/screenshots/episode.jpg"><img src="docs/screenshots/episode.jpg" alt="Episode detail page" width="100%" /></a>
      <br />
      <sub><strong>Episodes</strong>: Resume / Start Over, the series breadcrumb and the rest of the season</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="docs/screenshots/library.jpg"><img src="docs/screenshots/library.jpg" alt="Movies library grid" width="100%" /></a>
      <br />
      <sub><strong>Libraries</strong>: infinite-scrolling poster grid with sort, genre, rating, year and watched filters</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="docs/screenshots/player.jpg"><img src="docs/screenshots/player.jpg" alt="AetherEngine player with the Info panel open" width="100%" /></a>
      <br />
      <sub><strong>Player</strong>: Liquid Glass HUD with Info, Chapters and Media Info panels</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="docs/screenshots/pairing.jpg"><img src="docs/screenshots/pairing.jpg" alt="Device pairing screen with QR code" width="100%" /></a>
      <br />
      <sub><strong>Sign-In</strong>: scan the QR code or enter the code on any signed-in device</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="docs/screenshots/settings.jpg"><img src="docs/screenshots/settings.jpg" alt="Settings" width="100%" /></a>
      <br />
      <sub><strong>Settings</strong>: appearance, player engine, languages, anime Sub/Dub, auto-skip and subtitle style</sub>
    </td>
  </tr>
</table>

---

## Features

- **Made for the living room.** Liquid Glass sidebar navigation, focus-driven Home hero, parallax cards, and System / Light / Dark appearance. Playback always stays cinema-dark.
- **On iPhone and iPad too.** Tab bar on iPhone, a sidebar like the Apple TV app on iPad, Dynamic Type, a touch player with double-tap skips and trickplay scrubbing, Picture in Picture, AirPlay, background audio and lock-screen controls. Approve an Apple TV's sign-in code from Settings.
- **Plays almost anything, directly.** The default [AetherEngine](https://github.com/superuser404notfound/AetherEngine) player uses FFmpeg + VideoToolbox to Direct Play MKV, WebM, TS and MP4, including Hi10P anime, HDR10 / HDR10+ / Dolby Vision with display switching, and E-AC-3 Atmos passthrough. Apple's native `AVPlayerViewController` is available as a fallback in Settings.
- **Subtitles done properly.** Styled ASS/SSA signs anchored where the typesetter put them, PGS / DVB / DVD bitmap subtitles, and a subtitle style (size, colour, background, outline) synced with lune-web.
- **Skip the boring bits.** Skip Intro, Recap and Credits from container chapters and TheIntroDB / IntroDB community timestamps, with per-segment auto-skip (off, countdown or instant). Up Next takes over when the credits start.
- **Remote that feels right.** Clicks skip ±10 s and swipes reveal the HUD. While paused, the scrubber shows trickplay previews before you commit to a seek.
- **Easy sign-in.** RFC 8628 device pairing with a QR code, or username / password with TOTP 2FA. Tokens live in the Keychain and refresh automatically.
- **Your whole Lune.** Home, Movies, TV Shows and Anime libraries, My List, Search with genre discovery, cast pages, and Media Requests. Anime Sub/Dub and language preferences sync with the server.
- **Always fresh.** Screens refresh after playback, when you come back to the app, and when you switch tabs, so progress from other devices shows up without a relaunch.

---

## Requirements

- A Mac with **Xcode 26** or later (tvOS 26 SDK). Use Apple silicon to build for the Simulator (see below).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- An Apple TV 4K or the tvOS Simulator, running **tvOS 26** or later, and/or an iPhone / iPad or the iOS Simulator, running **iOS 26** or later
- A running [Lune Server](https://github.com/LuneServer/lune), reachable over the LAN (`http://<host>:5863`), HTTPS or Tailscale

## Building

`Lune.xcodeproj` is generated from `project.yml` and is not checked in.

```bash
xcodegen generate
```

```bash
open Lune.xcodeproj
```

Or build for the Simulator from the command line:

```bash
xcodebuild -project Lune.xcodeproj -scheme LuneTV \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' build

xcodebuild -project Lune.xcodeproj -scheme LuneiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

> AetherEngine's Dolby Vision library ships arm64 only, so build against a concrete Apple silicon simulator. `generic/platform=tvOS Simulator` (or `iOS Simulator`) also links x86_64 and fails.

To run on a real device, open the project in Xcode, pick your development team under **Signing & Capabilities** for the `LuneTV` or `LuneiOS` target, and choose your Apple TV, iPhone or iPad as the run destination.

### Tests

```bash
swift test --package-path Packages/LuneKit
```

### Brand assets

The layered tvOS parallax icon, the Top Shelf images and the iOS app icon are generated from [`lune-brand`](https://github.com/LuneServer/lune-brand) geometry:

```bash
swift Scripts/generate_brand_assets.swift
```

---

## Project Layout

| Module | Path | Purpose |
|---|---|---|
| **LuneTV** | [`Apps/LuneTV`](Apps/LuneTV) | The tvOS app: navigation, Home, libraries, detail pages, search, requests, settings, and both players. |
| **LuneiOS** | [`Apps/LuneiOS`](Apps/LuneiOS) | The iPhone / iPad app: tab and sidebar shell, Home, libraries, detail pages, search, settings, and the touch player. |
| **Shared** | [`Apps/Shared`](Apps/Shared) | App code compiled into both apps: routing, formatting, artwork loading, filter state and AetherEngine helpers. |
| **LuneKit** | [`Packages/LuneKit`](Packages/LuneKit) | Swift 6 API client and DTOs matching Lune's OpenAPI schema, device pairing and token refresh, Keychain storage, the artwork cache, and playback negotiation. |
| **LuneUI** | [`Packages/LuneUI`](Packages/LuneUI) | Liquid Glass design system: `lune-brand` colour and type tokens, the Horizon mark, cards, scrims and badges. |

See [AGENTS.md](AGENTS.md) for the architecture, design rules and contribution workflow.

---

## License

Licensed under the [GNU Affero General Public License v3.0](LICENSE). Third-party notices and licenses are listed in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

The screenshots use a made-up demo library: every title, synopsis, cast member and poster in them is fictional and was generated for this README.
