# LayoutFlip

An open-source macOS menu bar utility for switching between English and Ukrainian keyboard layouts.

## Current status

Version 1.0 suggests or automatically applies corrections for words typed in the wrong layout, protects AI commands and technical terms, and supports per-app profiles, imported terms and global shortcuts. It also includes Cleaning Mode, CPU, RAM and SSD indicators, and seasonal desktop decorations, all in a native Liquid Glass interface.

## Build locally

Use Xcode with Swift 6.2 or newer and the macOS 26 SDK or newer. LayoutFlip requires macOS 26.0 or later. Open `LayoutFlip.xcodeproj` and run the shared `LayoutFlip` scheme, or build and test from the command line.

```zsh
xcodebuild -project LayoutFlip.xcodeproj -scheme LayoutFlip -configuration Debug -destination 'platform=macOS' build
swift test --package-path KeySwitchKit
```

The app target wires together three local Swift package modules. `KeySwitchCore` contains domain rules and interfaces, `KeySwitchPlatform` integrates with macOS, and `KeySwitchUI` contains the SwiftUI views.

## Download

Download the latest `LayoutFlip-<version>.dmg` from [GitHub Releases](https://github.com/dymytrii-tretiakov/layoutflip/releases), open it and drag LayoutFlip to Applications. The app is signed with Developer ID and notarized by Apple. It is not on the Mac App Store, because the App Sandbox blocks the Accessibility access LayoutFlip needs.

## Release

Releases ship as notarized disk images on GitHub Releases. One-time setup on the release Mac:

1. A local `Developer ID Application` certificate for team `4WYV4L7JJ8` in the login keychain (`security find-identity -v -p codesigning` lists it). If Xcode refuses to create it, make a CSR in Keychain Access and create the certificate at developer.apple.com.
2. A notarytool keychain profile: `xcrun notarytool store-credentials layoutflip-notary --apple-id <Apple ID> --team-id 4WYV4L7JJ8`, with an app-specific password.

To cut a release:

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `Configuration/Base.xcconfig` and merge to `main`.
2. From a clean checkout of `main`, run `scripts/release.sh`. It archives, exports with Developer ID, notarizes and staples the app and the disk image, verifies both with `stapler` and `spctl`, and writes `build/release/LayoutFlip-<version>.dmg` plus a SHA-256 file.
3. Publish: `gh release create v<version> build/release/LayoutFlip-<version>.dmg build/release/LayoutFlip-<version>.dmg.sha256 --title "LayoutFlip <version>" --notes-file <notes>`.

## Privacy and license

- Privacy & License: [English](https://dymytrii-tretiakov.github.io/layoutflip/), [українською](https://dymytrii-tretiakov.github.io/layoutflip/uk/)
- [MIT License](LICENSE)
