# PaneHarbor: working notes

Native macOS multitasking app. Swift 5 mode, SwiftUI + AppKit, macOS 13+, universal, no third-party runtime dependencies.
Originally specified as "DeskOrbit"; renamed because another macOS app uses that name.

## Commands
- `make build` / `make test` / `make package` / `make verify`; `scripts/measure.sh` for idle CPU and memory
- `scripts/integration.sh` controls real windows (CI, or `PANEHARBOR_ALLOW_REAL_WINDOWS=1`)
- `scripts/screenshots.sh` renders the UI with fictional data
- `xcodegen generate` after adding, moving or removing files; commit the project
- Everything works with only the Command Line Tools (SDK 26.5 or older); UI tests need Xcode

## Architecture
- `Sources/` is the static library `PaneHarborCore`; `App/` holds only `main.swift`, Info.plist and assets
- `AppModel` creates and connects all managers. Dependencies come in through protocols; tests use `TestSupport/FakeSystem.swift`
- All window changes go through `WindowService.apply`, which records undo history and marks our own changes
- Coordinates are global, top-left origin (Accessibility convention)
- `CGRect` is `Hashable` only on macOS 15+: never synthesize `Hashable` over a frame

## Rules
- No AI features, network code, analytics, private APIs, shell execution or web views in the app
- Scripts delete only through `remove_generated` in `scripts/common.sh`
- Never log titles, paths, URLs or clipboard text
- A disabled module must stop its observers, timers and polling
- Version lives in `project.yml` (`MARKETING_VERSION`); see docs/RELEASING.md
