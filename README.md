# Klavomova

An open-source macOS menu bar utility for switching between English and Ukrainian keyboard layouts.

## Current status

The initial version includes the menu bar app, a native Liquid Glass interface, and an Input Monitoring and Accessibility setup screen.

Automatic layout correction, AI slash-command handling, global shortcuts, Cleaning Mode, and CPU, RAM, and SSD indicators are planned.

## Build locally

Use Xcode with Swift 6.2 or newer and the macOS 26 SDK or newer. Klavomova requires macOS 26.0 or later. Open `Klavomova.xcodeproj` and run the shared `Klavomova` scheme, or build and test from the command line.

```zsh
xcodebuild -project Klavomova.xcodeproj -scheme Klavomova -configuration Debug -destination 'platform=macOS' build
swift test --package-path KeySwitchKit
```

The app target wires together three local Swift package modules. `KeySwitchCore` contains domain rules and interfaces, `KeySwitchPlatform` integrates with macOS, and `KeySwitchUI` contains the SwiftUI views.

## Privacy and license

- [Privacy & License](https://dymytrii-tretiakov.github.io/klavomova/)
- [MIT License](LICENSE)
