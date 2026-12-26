# Testing

| Command | Covers |
| --- | --- |
| `make test` | 98 unit and logic tests, plus the check that scripts delete only generated files |
| `scripts/test.sh --ui` | The same, plus 4 interface tests. Needs Xcode |
| `scripts/integration.sh` | 21 checks that control real TextEdit windows |
| `make verify` | Checksums, both architectures, signature, linked libraries, personal paths, and launching the packaged app |

The integration script moves and minimizes windows. It runs in CI, and on your own Mac only if you set `DESKORBIT_ALLOW_REAL_WINDOWS=1` and allow Accessibility for your terminal.

Without Xcode, `scripts/test.sh` uses a small stand-in for XCTest in `scripts/xctest-shim`. CI always uses Apple's XCTest.

## What has been checked for 1.0.1

| Area | How | Status |
| --- | --- | --- |
| Logic of all eight features | Unit tests on Apple Silicon and Intel | Automated |
| Setup, every page, creating a workspace and recipe, closing the window | Interface tests on macOS 26 | Automated |
| Finding, arranging, minimizing and restoring real windows; undo and redo; linked moving; sessions; parking; pasting; global shortcut; reopening apps | TextEdit on macOS 26 | Automated |
| Missing Accessibility permission | Unit and interface tests | Automated |
| Restart, crash recovery, damaged and older data files | Unit tests | Automated |
| Copying data from PaneHarbor 1.0.0 | Unit tests, and the real 1.0.0 app on macOS 26 | Automated |
| Process exit, file and download watching, power assertions | Unit tests with real processes, files and IOKit | Automated |
| Light and dark appearance, minimum window size | Reviewed screenshots | By eye |
| Every page rendered by the Intel code | Rosetta on macOS 27.3.1 | By script |
| Packaged app on Apple Silicon, and its Intel code under Rosetta | macOS 27.3.1 | Automated |

## Not checked

- Window control on a physical Intel Mac. Unit tests pass on Intel hardware, but the desktop of GitHub's Intel machines does not answer Accessibility requests, even from TextEdit.
- Real external displays, and connecting or disconnecting them. The geometry is unit tested with simulated displays.
- macOS 13, 14 and 15. The app is built for macOS 13 and newer features are guarded, but it was run only on macOS 26 and 27.
- Window control with apps other than TextEdit, such as Safari, Chrome, VS Code, Numbers and Excel.
- Allowing Accessibility through System Settings by hand, opening at login, notifications on screen, parking previews, and a full VoiceOver review.
- Battery changes on real hardware. The rules are unit tested.

Reports about any of these are welcome in [issues](https://github.com/vishalsahilai/DeskOrbit/issues).
