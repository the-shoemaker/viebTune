# viebTune

A music player for Plex and Jellyfin, for macOS and iPhone, in SwiftUI. How to build and try it: [README.md](README.md).

## Rules

- `Sources/viebTune/Parts` is shared with other apps and copied in from outside. Don't change it here.
- Where a list ends: right up to a real edge (divider, window, card) without a fade. Under a title, field, pinned row or floating button it fades, long and eased, on its way behind that thing (`PartFade`, `PartFadingScroll`). The whole rule: "Where a list ends" in the README of AppParts.
- Every version has an entry in `Sources/viebTune/App/Releases.swift`. The newest one is the app's version. German texts are in `Resources/de.lproj`; `scripts/texts.py` tells what's missing.
- Build files go to `~/Library/Caches/viebTune-build`, never into this folder.
- Try things with the pretend servers in `scripts/dev`, not with a real library.
- `scripts/local.env` (not in Git) can set another bundle ID for your own copy, with data of its own.

## Releases

- Use the `apple-release` skill for every release. macOS: GitHub + Homebrew, tag `vX.Y.Z`. iPhone/iPad: App Store, tag `ios-vX.Y.Z`, on GitHub always with `--latest=false`.
- Third number: fixes and polish. Second: new features. First: large redesign or breaking change.
- After finishing work, compare with the last release tag. If a release is worthwhile, recommend it with version number and reason, then wait. Never raise the version, tag or publish without the user's OK.
- "Just release the Mac version" means a quick macOS release with the third number raised.
- All public texts (README, release notes, website, store, app): no em or en dashes, plain human wording, no advertising phrases. Details: "Writing" in the `apple-release` skill.
- Settings, About page and release notes in the app follow `references/app-settings.md` in the `apple-release` skill.
- Pictures for the README: real app with the invented library of `scripts/dev/mock-plex.py --demo`. The banner is made from `design/store/banner.html`.
- Sparkle: key account `ed25519`, feed `https://github.com/the-shoemaker/viebTune/releases/latest/download/appcast.xml`. Never change the key or feed address, or the bundle ID `ch.nsbmedia.viebtune` after the first public release.
