# Third-Party Licenses

Lune for Apple TV (`LuneServer/lune-apple`) is licensed under the [GNU Affero General Public License v3.0](LICENSE) (`AGPL-3.0-only`).

This document lists the third-party Swift packages linked into the `LuneTV` app, with their copyright notices and licenses. Versions are the ones Swift Package Manager currently resolves for `project.yml`. Apple system frameworks (SwiftUI, AVKit, AVFoundation, VideoToolbox and so on) are not listed.

---

## 1. Swift Packages

| Package | Version | License | Copyright |
|---|---|---|---|
| [`AetherEngine`](https://github.com/superuser404notfound/AetherEngine) | `7.76.0` | LGPL-3.0 with an App Store / DRM exception | Copyright (C) 2026 Vincent Herbst |
| [`FFmpegBuild`](https://github.com/superuser404notfound/FFmpegBuild) *(via AetherEngine)* | `3.19.3` | LGPL-2.1-or-later, plus the component licenses below | FFmpeg developers; packaging by Vincent Herbst |
| [`LibDovi`](https://github.com/superuser404notfound/LibDovi) *(via AetherEngine)* | `2.2.0` | MIT | Copyright (c) 2026 Vincent Herbst (packaging); libdovi: Copyright (c) quietvoid and contributors |
| [`SMBClient`](https://github.com/kishikawakatsumi/SMBClient) *(via AetherEngine)* | `0.3.1` | MIT | Copyright (c) 2024 Kishikawa Katsumi |

### Components inside FFmpegBuild

FFmpegBuild ships prebuilt xcframeworks made from these components (see its [`LICENSES/README.md`](https://github.com/superuser404notfound/FFmpegBuild/tree/main/LICENSES)):

| Component | License |
|---|---|
| [FFmpeg](https://ffmpeg.org/) (libavcodec, libavformat, libavutil, libswresample, libswscale, libavfilter), built without `--enable-gpl` or `--enable-version3` | LGPL-2.1-or-later |
| [dav1d](https://code.videolan.org/videolan/dav1d) | BSD-2-Clause |
| [zimg](https://github.com/sekrit-twc/zimg) | WTFPL |
| [libzvbi](https://github.com/zapping-vbi/zvbi), with its GPL-2 files removed | LGPL-2.0-or-later (conveyed under LGPL-2.1); `ure.c` under MIT |

### libdovi inside LibDovi

`Dovi.xcframework` contains the compiled `dolby_vision` Rust crate (libdovi) from [dovi_tool](https://github.com/quietvoid/dovi_tool), Copyright (c) quietvoid and contributors. It is dual-licensed MIT OR Apache-2.0 and used here under the MIT option.

---

## 2. AetherEngine App Store / DRM Exception

AetherEngine adds this permission to LGPL-3.0, under GPL-3.0 section 7. It allows binaries that include AetherEngine to be distributed through app stores and beta platforms such as the Apple App Store and TestFlight, even where the platform's terms restrict re-signing, impose DRM, or prevent end users from re-linking the installed binary. It applies only to binary distribution. The complete corresponding source stays available upstream with every LGPL / GPL right intact. The full wording is in AetherEngine's [`LICENSE`](https://github.com/superuser404notfound/AetherEngine/blob/main/LICENSE).

---

## 3. License Texts

The full texts of the licenses above:

- **GNU LGPL v3.0:** <https://www.gnu.org/licenses/lgpl-3.0.txt> (with the GNU GPL v3.0 it builds on: <https://www.gnu.org/licenses/gpl-3.0.txt>)
- **GNU LGPL v2.1:** <https://www.gnu.org/licenses/old-licenses/lgpl-2.1.txt>
- **BSD-2-Clause (dav1d):** <https://code.videolan.org/videolan/dav1d/-/blob/master/COPYING>
- **WTFPL (zimg):** <https://github.com/sekrit-twc/zimg/blob/master/COPYING>

### MIT License

Applies to: `LibDovi` (packaging), libdovi (`dolby_vision` crate, under its MIT option), `SMBClient`, and libzvbi's `ure.c`. Each carries its own copyright line, listed above.

```text
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## 4. Brand Assets

The Lune name, Horizon mark, app icon and Top Shelf artwork come from [`LuneServer/lune-brand`](https://github.com/LuneServer/lune-brand) and are covered by that repository's license, not by this one.
