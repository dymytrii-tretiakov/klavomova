# Klavomova

## Project and checks

- Open `Klavomova.xcodeproj` and use the shared `Klavomova` scheme. macOS 26.0 is the minimum. Use an Xcode toolchain with Swift 6.2 or newer and the macOS 26 SDK or newer.
- Build from this directory with `xcodebuild -project 'Klavomova.xcodeproj' -scheme 'Klavomova' -configuration Debug -destination 'platform=macOS' build`.
- Run package tests with `swift test --package-path KeySwitchKit`. Use Swift Testing for deterministic domain and application behavior. Check permission prompts, keyboard focus and system event behavior on a real user session.
- Keep deployment and signing defaults in `Configuration/Base.xcconfig`. Keep the bundle identifier stable because app identity affects system permissions.
- Respond in Ukrainian. Keep code, technical identifiers, code comments and commit messages in English.

## Dependency rules

- The app target is the composition root. Inject real dependencies there and use fakes or fixed values for tests and previews.
- `KeySwitchCore` owns domain values, decision rules and application ports. Keep it free of SwiftUI, AppKit, Accessibility and event taps.
- `KeySwitchPlatform` implements the ports using macOS APIs. It depends on Core and owns permissions, system callbacks and resource lifetimes.
- `KeySwitchUI` depends on Core. Use native SwiftUI controls, native Liquid Glass, visible keyboard focus and explicit accessibility labels. Keep business rules out of views.
- Add a dependency or target when it enforces a real boundary. Add shared helpers when there is a concrete reuse case.

## Project skills

- Use [key-switch-input](.agents/skills/key-switch-input/SKILL.md) for layout correction, protected tokens, suggestions, keyboard interaction and editor compatibility.
- Use [key-switch-cleaning](.agents/skills/key-switch-cleaning/SKILL.md) for the planned cleaning screen, event filtering, countdown and typed unlock.
