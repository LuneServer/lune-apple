# Releasing

## Today

There's no release workflow yet. CI (`.github/workflows/ci.yml`) only runs the `LuneKit` tests on pushes to `main` and on pull requests. Releases are cut by hand:

1. Make sure `main` is green.
2. Set the version and build number for `LuneTV` and `LuneiOS` in `project.yml`, then run `xcodegen generate`.
3. In Xcode, archive each scheme (`LuneTV`, `LuneiOS`) with the release signing team and distribute it through App Store Connect.
4. Tag the commit `vX.Y.Z` and create a GitHub release with the notes.

## Release notes

Every release's notes must state which Lune server versions it supports, for example "Works with Lune server 0.9 and later."

## Later

- Ship pre-release builds through a TestFlight beta group before the App Store.
- Automate the archive and upload from a tag, and add release-please to match [LuneServer/lune](https://github.com/LuneServer/lune).
