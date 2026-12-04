<div align="center">

<img src=".github/assets/icon.png" width="128" height="128" alt="LayoutFlip icon">

# LayoutFlip

**Fixes English and Ukrainian words typed in the wrong keyboard layout, right where you type.**

[![Latest release](https://img.shields.io/github/v/release/dymytrii-tretiakov/layoutflip?label=release)](https://github.com/dymytrii-tretiakov/layoutflip/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple)](https://github.com/dymytrii-tretiakov/layoutflip/releases/latest)
[![Notarized](https://img.shields.io/badge/Developer%20ID-notarized-2ea44f)](#install)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**English** · [Українська](README.uk.md)

[**Download LayoutFlip for Mac**](https://github.com/dymytrii-tretiakov/layoutflip/releases/latest)

</div>

---

Typed a whole word before noticing the keyboard was on the wrong layout? LayoutFlip lives in the menu bar and fixes it for you:

| You typed | Layout was | LayoutFlip offers |
| --- | --- | --- |
| `ghbdsn` | English | `привіт` |
| `руддщ` | Ukrainian | `hello` |

## Features

**Fix words as you type**
- Each word is checked when you press Space; the fix appears in a small panel next to the cursor.
- Automatic correction applies confident fixes for you. It stays off until you turn it on.
- Undo the last correction, or select any text and convert it to the other layout.
- Everything works from the keyboard: open the panel, accept, dismiss or keep a word as typed.

**Stays out of your way**
- AI commands and technical terms are left untouched.
- A mode for each app: Automatic, Suggestions Only or Off.
- Local exceptions keep words as typed; import your own list of terms.
- Password fields and macOS Secure Input are always ignored.

**More in the menu bar**
- Cleaning Mode blocks the keyboard, trackpad and mouse so you can wipe them. Type `unlock` to finish early.
- CPU, memory and startup disk indicators with charts for the last five minutes.
- From December 18 to January 15, an optional garland and snow decorate the desktop.

Native Liquid Glass interface, in English and Ukrainian.

## Privacy

LayoutFlip works entirely on your Mac. It has no accounts, analytics, ads or network connections. What you type is never sent anywhere, logged or kept as a history. Read the [privacy policy](https://dymytrii-tretiakov.github.io/layoutflip/).

## Install

1. Download `LayoutFlip-<version>.dmg` from [the latest release](https://github.com/dymytrii-tretiakov/layoutflip/releases/latest).
2. Open it and drag **LayoutFlip** to **Applications**.
3. Launch LayoutFlip and grant the permissions it asks for in System Settings → Privacy & Security:
   - **Input Monitoring** to notice words typed in the wrong layout;
   - **Accessibility** to replace them.

   Notifications are optional.

Requires macOS 26.0 or later. The app is signed with Developer ID and notarized by Apple. It is not on the Mac App Store, because the App Sandbox blocks the Accessibility access LayoutFlip needs. Each release lists a SHA-256 checksum for the disk image.

## Build from source

Use Xcode with Swift 6.2 or newer and the macOS 26 SDK or newer. Open `LayoutFlip.xcodeproj` and run the shared `LayoutFlip` scheme, or build and test from the command line:

```zsh
xcodebuild -project LayoutFlip.xcodeproj -scheme LayoutFlip -configuration Debug -destination 'platform=macOS' build
swift test --package-path KeySwitchKit
```

The app target wires together three local Swift package modules: `KeySwitchCore` holds domain rules and interfaces, `KeySwitchPlatform` integrates with macOS, and `KeySwitchUI` contains the SwiftUI views.

<details>
<summary><b>Cutting a release</b> (maintainers)</summary>

Releases ship as notarized disk images on GitHub Releases. One-time setup on the release Mac:

1. A local `Developer ID Application` certificate for team `4WYV4L7JJ8` in the login keychain (`security find-identity -v -p codesigning` lists it). If Xcode refuses to create it, make a CSR in Keychain Access and create the certificate at developer.apple.com.
2. A notarytool keychain profile: `xcrun notarytool store-credentials layoutflip-notary --apple-id <Apple ID> --team-id 4WYV4L7JJ8`, with an app-specific password.

To cut a release:

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `Configuration/Base.xcconfig` and merge to `main`.
2. From a clean checkout of `main`, run `scripts/release.sh`. It archives, exports with Developer ID, notarizes and staples the app and the disk image, verifies both with `stapler` and `spctl`, and writes `build/release/LayoutFlip-<version>.dmg` plus a SHA-256 file.
3. Publish: `gh release create v<version> build/release/LayoutFlip-<version>.dmg build/release/LayoutFlip-<version>.dmg.sha256 --title "LayoutFlip <version>" --notes-file <notes>`.

</details>

## Support

Report bugs and ask questions in [GitHub Issues](https://github.com/dymytrii-tretiakov/layoutflip/issues). Keep personal information out of public issues.

## License

[MIT](LICENSE) © 2026 Dymytrii Tretiakov
