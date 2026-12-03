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

## Privacy and license

- Privacy & License: [English](https://dymytrii-tretiakov.github.io/layoutflip/), [українською](https://dymytrii-tretiakov.github.io/layoutflip/uk/)
- [MIT License](LICENSE)
