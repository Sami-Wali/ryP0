# Contributing to ryP0

Thank you for helping improve ryP0.

## Report a bug or suggest a feature

Open a [GitHub issue](https://github.com/Sami-Wali/ryP0/issues). For a bug, include the ryP0 version, iOS version, installation environment, steps to reproduce, expected behavior, and actual behavior. Remove any private information from screenshots or logs.

## Submit a pull request

1. Fork this repository and clone your fork.
2. Create a branch from the current `main`.
3. Make a focused change that follows the existing Swift and SwiftUI architecture.
4. Add or update tests for the behavior you changed.
5. Build and test with Xcode using the `ryP0` scheme.
6. Commit with a descriptive message and open a pull request against `main`.
7. Describe what changed, why, and how it was tested. Include screenshots for UI changes.

## Repository layout

| Location | What belongs here |
| --- | --- |
| [ryP0/App](ryP0/App/) | App entry point, feature screens, design system, models, and services |
| [Shared](ryP0/Shared/) and [Widgets](ryP0/Widgets/) | Shared Live Activity types and the download widget |
| [Resources](ryP0/Resources/) | App artwork, audio, localization, property lists, and entitlements |
| [Tests](Tests/) | Tests grouped by feature and shared test support |
| [docs](docs/) | Release notes and the [installer integration guide](docs/installer-protocol/README.md) |
| [assets](assets/) | Public icons, screenshots, and theme previews |

Keep published paths under `assets/` stable because external links may depend on them. For artwork bundled with the app, edit [Media.xcassets](ryP0/Resources/Media.xcassets/) or the [app icon](ryP0/Resources/ryP0.icon/).

## Local builds

Open `ryP0.xcodeproj` in Xcode, or run:

```sh
./Build.command --simulator
```

For an unsigned device IPA, run `./Build.command`. The output is written inside `build/`. The IPA requires signing before installation.

## Project boundaries

Keep changes focused on the public iOS client. Do not commit signing certificates, tokens, passwords, private service configuration, local Xcode user data, or build outputs. Avoid changing the live catalog (`repo.json`) unless the pull request specifically concerns catalog data. Follow the [GPL-3.0-only license](LICENSE) for source contributions and respect third-party asset rights.

Security-sensitive issues should be reported privately to the maintainer rather than disclosed in a public issue or pull request.
