# Building

```sh
git clone https://github.com/vishalsahilai/PaneHarbor.git
cd PaneHarbor
make bootstrap
make build
open build/PaneHarbor.app
```

You need either Xcode 26 or later, or only the Command Line Tools (`xcode-select --install`). With Xcode you can also open `PaneHarbor.xcodeproj` and run the `PaneHarbor` scheme.

| Command | Result |
| --- | --- |
| `make build` | Universal app in `build/` |
| `make test` | Automated tests |
| `make package` | DMG, ZIP and checksums in `dist/` |
| `make verify` | Checks the packages and launches the app |
| `make assets` | Redraws the icon and artwork |
| `make clean` | Deletes generated files in `build/` and `dist/` only |

`PaneHarbor.xcodeproj` is generated from `project.yml`. After adding or removing files, run `make project`, which needs [XcodeGen](https://github.com/yonaskolb/XcodeGen).

Each ad-hoc build has a new signature, so macOS asks for Accessibility again after a rebuild.

Without Xcode, builds use an SDK from 26.5 or earlier, because the SwiftUI macros in newer SDKs are part of Xcode.
