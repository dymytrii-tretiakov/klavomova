# LayoutFlip

## Project and checks

- Open `LayoutFlip.xcodeproj` and use the shared `LayoutFlip` scheme. macOS 26.0 is the minimum. Use an Xcode toolchain with Swift 6.2 or newer and the macOS 26 SDK or newer.
- Build from this directory with `xcodebuild -project 'LayoutFlip.xcodeproj' -scheme 'LayoutFlip' -configuration Debug -destination 'platform=macOS' build`.
- Run package tests with `swift test --package-path KeySwitchKit`. Use Swift Testing for deterministic domain and application behavior. Check permission prompts, keyboard focus and system event behavior on a real user session.
- Keep deployment and signing defaults in `Configuration/Base.xcconfig`. Keep the bundle identifier `app.layoutflip.mac` stable: app identity carries the granted system permissions and the stored settings. The app was renamed from Klavomova to LayoutFlip on 2026-12-03 after a name and trademark check, and its bundle identifier moved from `app.switchset.mac` to `app.layoutflip.mac` with version 1.0. The `KeySwitch*` package names and the `KV-` task IDs deliberately keep their old names.
- Respond in Ukrainian. Keep code, technical identifiers, code comments and commit messages in English.

## Task status

- Track work in [TASKS.md](TASKS.md). Keep task IDs stable and update the status alongside the work.
- Move a task from `TODO` to `RFT` after implementation and agent verification. Move it from `RFT` to `DONE` only after the user confirms that the specific task passed their testing.

## Design references

- Review the matching prototype before implementing or reviewing UI work. Use [TASKS.md](TASKS.md) for the task scope and acceptance criteria.
- [Menu bar and Settings prototype](https://design.penpot.app/?screen=viewer&file-id=eefcddd4-c46e-813b-8009-0a54d37b9e79&page-id=eefcddd4-c46e-813b-8009-0a54d37b9e7a&section=interactions&index=3) (KV-19) covers EN ↔ УК switching, Settings, and missing input permissions.
- [Cleaning Mode and Mac resources prototype](https://design.penpot.app/?screen=viewer&file-id=eefcddd4-c46e-813b-8009-0a54d37b9e79&page-id=9e0e2fe3-93ee-8080-8009-0a580cfcf22b&section=interactions&index=0) (KV-20) covers KV-11 through KV-14. The Penpot boards show the cleaning flow, countdown states, and CPU/RAM/SSD popover. The [local interactive preview](/Users/dima/.codex/visualizations/2026/12/03/01a23c39-0a04-76b0-9934-a604980388cb/klavomova-cleaning-and-mac.html) shows the per-letter spring animation for `unlock`, resource toggles, and seasonal effects. It lives on this Mac in the original Codex chat's visualization directory, simulates input suppression, and uses sample metrics.
- [Caret popup prototype](https://design.penpot.app/?screen=viewer&file-id=eefcddd4-c46e-813b-8009-0a54d37b9e79&page-id=36a4f1ab-7e57-80d6-8009-0a5ad0590dc9&section=interactions&index=0) (KV-22) covers KV-06 and KV-07. It shows the passive suggestion, keyboard action panel, fallback below the caret or in the menu bar, and dismissal when the input context changes.
- [Independent resource indicators](https://design.penpot.app/?screen=viewer&file-id=eefcddd4-c46e-813b-8009-0a54d37b9e79&page-id=9e0e2fe3-93ee-8080-8009-0a580cfcf22b&section=interactions&index=16) shows all CPU, RAM, and SSD toggle combinations for KV-14.
- [Seasonal effects prototype](https://design.penpot.app/?screen=viewer&file-id=eefcddd4-c46e-813b-8009-0a54d37b9e79&page-id=36a4f1ab-7e57-80d6-8009-0a5b8e47f11c&section=interactions&index=7) (KV-23) and the local interactive preview above cover KV-24 and KV-25. Choose January 1 as the demo date to display the seasonal switches. The prototype predates the move to the desktop: the garland and the snow are drawn by `SeasonalDesktopOverlay`, one click-through panel per screen just below the menu bar level, never inside LayoutFlip's own windows. Keep it a visual layer that takes no input or focus, draw it with Core Animation layers rather than per-frame full-screen redraws, use damped motion for pointer response and honor Reduce Motion.
- [Editable Penpot file](https://design.penpot.app/?screen=workspace&team-id=eefcddd4-c46e-813b-8009-0a52bf355def&project-id=eefcddd4-c46e-813b-8009-0a52bf383aba&file-id=eefcddd4-c46e-813b-8009-0a54d37b9e79&page-id=eefcddd4-c46e-813b-8009-0a54d37b9e7a) contains the prototype pages and requires Penpot access.
- The app icon is the Icon Composer document [Design/LayoutFlip.icon](Design/LayoutFlip.icon): a glass key with «ї». The target compiles it as its app icon (`ASSETCATALOG_COMPILER_APPICON_NAME = LayoutFlip`), and `BrandGlyph` shows the same icon inside the app. Its four SVG layers are mirrored in [Design/IconLayers](Design/IconLayers); keep both copies identical. Back to front, one group each: `01-Key-base` (glass, 50% translucency), `02-Key-face` (glass), `03-Yi-stem` (flat ink), `04-Yi-dots` (glass). The background gradient and the light fill of the letter in the Dark appearance live in `icon.json`. Preview a change with `ictool` from `Icon Composer.app/Contents/Executables` before committing it.
- The menu bar item uses one monochrome 16 pt template per `StatusIcon` state: [MenuBarIcon.svg](Design/MenuBarIcon.svg) (idle), [MenuBarIconSuggestion.svg](Design/MenuBarIconSuggestion.svg), [MenuBarIconPaused.svg](Design/MenuBarIconPaused.svg) and [MenuBarIconAccess.svg](Design/MenuBarIconAccess.svg). Missing access outranks a pause, and a pause outranks a waiting suggestion.

## Dependency rules

- The app target is the composition root. Inject real dependencies there and use fakes or fixed values for tests and previews.
- `KeySwitchCore` owns domain values, decision rules and application ports. Keep it free of SwiftUI, AppKit, Accessibility and event taps.
- `KeySwitchPlatform` implements the ports using macOS APIs. It depends on Core and owns permissions, system callbacks and resource lifetimes.
- `KeySwitchUI` depends on Core. Use native SwiftUI controls, native Liquid Glass, visible keyboard focus and explicit accessibility labels. Keep business rules out of views.
- Liquid Glass: one glass layer per surface, plain fills and highlights on top of it; glass buttons only on windows that are not glass themselves. Animate navigation inside an open panel, never the act of opening it.
- Seasonal icons: every menu bar state has a `MenuBarIconSeasonal*` twin in `Design/`, and `BrandMark` draws the snow cap over the app icon at run time. The calendar picks the set (`MacSeasonalPreferences.isAvailable`); a new menu bar state needs both drawings.
- Seasonal desktop layer: its panels sit behind every window. `SeasonalDesktopOverlay` learns about windows (id and frame) and the Dock through closures the app target injects, so the UI target makes no window-list or Accessibility calls. `MacDockFrame` needs the Accessibility permission the app already has and never asks for it; without an answer the snow uses the full width of the screen's bottom edge.
- Add a dependency or target when it enforces a real boundary. Add shared helpers when there is a concrete reuse case.

## Project skills

- Use [key-switch-input](.agents/skills/key-switch-input/SKILL.md) for layout correction, protected tokens, suggestions, keyboard interaction and editor compatibility.
- Use [key-switch-cleaning](.agents/skills/key-switch-cleaning/SKILL.md) for the planned cleaning screen, event filtering, countdown and typed unlock.
