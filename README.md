# Lune for Apple TV

Native Apple clients for **[Lune](https://github.com/LuneServer/lune)** (*"Your universe. Your media."*), starting with **LuneTV** for **tvOS 26+** designed with Apple's **Liquid Glass** design language and Lune's calm, cinema-first Obsidian minimalism.

## Highlights

- **Liquid Glass Native Experience:** Floating Liquid Glass `TabView` navigation, `GlassEffectContainer` action bars, full-bleed `.backgroundExtensionEffect()` hero artwork, and Apple TV parallax focus cards.
- **Effortless TV Sign-In:** Primary RFC 8628 device pairing with scannable QR code and tabular pairing code, plus username/password & TOTP 2FA fallback.
- **Cinema-Grade Playback:** Native `AVPlayerViewController` with Direct Play / HLS negotiation, HDR10 & Dolby Vision, native Liquid Glass **Skip Intro / Outro / Recap** contextual actions, custom Audio / Subtitle / Quality menus, and Up Next auto-advance.
- **Full Lune Feature Parity:** Home (Continue Watching, Next Up, Watchlist, Recently Added), Movies / TV Shows / Anime libraries with facet filters, Series & Episode detail pages, Cast & Genre discovery, Search, Media Requests, and user preferences (including Anime Subbed/Dubbed presets and opt-in poster badges).
- **3-Layer Parallax Brand Assets:** Generated directly from [`lune-brand`](https://github.com/LuneServer/lune-brand) geometry via `Scripts/generate_brand_assets.swift`.

## Architecture

| Module | Path | Purpose |
|---|---|---|
| **LuneKit** | `Packages/LuneKit` | Swift 6 strict-concurrency API client, OpenAPI DTOs, RFC 8628 & Bearer/Refresh auth, Keychain storage, authenticated artwork cache, and playback negotiation. |
| **LuneUI** | `Packages/LuneUI` | Liquid Glass design system, `lune-brand` color/typography tokens, Horizon mark, hero scrims, poster/backdrop cards, and cast portraits. |
| **LuneTV** | `Apps/LuneTV` | tvOS 26+ application target, screens, `AVPlayerViewController` integration, and layered `AppIcon.brandassets`. |

## Requirements

- macOS with **Xcode 26+** (tvOS 26.0+ SDK)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- A running [Lune Server](https://github.com/LuneServer/lune) instance (LAN HTTP `:5863`, HTTPS, or Tailscale)

## Building

```bash
# 1. (Optional) Regenerate layered App Icon & Top Shelf PNGs
swift Scripts/generate_brand_assets.swift

# 2. Generate Lune.xcodeproj from project.yml
xcodegen generate

# 3. Build for tvOS Simulator (or open Lune.xcodeproj in Xcode)
xcodebuild -project Lune.xcodeproj -scheme LuneTV \
  -destination 'generic/platform=tvOS Simulator' build
```

See [AGENTS.md](AGENTS.md) for detailed architecture, brand invariants, and contribution workflow.
