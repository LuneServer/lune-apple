# Contributing

Thanks for helping with Lune. This is a small project with one maintainer, so keep changes focused.

## Licence

Lune is licensed under the [GNU Affero General Public License v3.0](LICENSE). By contributing, you agree that your contributions are released under the same licence.

## Before you start

Open an issue before any big change, such as a new screen, a new dependency or a refactor. It saves you from building something that won't be merged. Small fixes can go straight to a pull request.

Report security problems privately. See [SECURITY.md](SECURITY.md).

## Build and test

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
# Tests (the same command CI runs)
swift test --package-path Packages/LuneKit

# Generate the Xcode project, then build
xcodegen generate
xcodebuild -project Lune.xcodeproj -scheme LuneTV \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' build
xcodebuild -project Lune.xcodeproj -scheme LuneiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Use an arm64 simulator as above. Edit `project.yml` rather than the generated `.xcodeproj`. [AGENTS.md](AGENTS.md) covers the architecture and design rules.

## Pull requests

- Branch from `main`. Don't push to it directly.
- Use a [conventional commit](https://www.conventionalcommits.org) title, such as `fix(tv): keep focus on the last card`. Titles drive the release notes.
- Add or update tests for changes in `LuneKit`.
- Check UI changes on a simulator or device, in dark and light appearance.
- CI must be green before merge.
