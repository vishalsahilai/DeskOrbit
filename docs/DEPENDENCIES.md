# Dependencies

The app has no third-party runtime dependencies. It uses only frameworks and libraries included with macOS: SwiftUI, AppKit, ApplicationServices, Carbon (hot keys), IOKit, CryptoKit, Security, ServiceManagement, UserNotifications, ScreenCaptureKit and SQLite.

| Development tool | License | Used for |
| --- | --- | --- |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen) | MIT | Regenerating the Xcode project |
| [ds_store](https://github.com/dmgbuild/ds_store), [mac_alias](https://github.com/dmgbuild/mac_alias) | MIT | Regenerating the disk image layout, only when it changes |
| `actions/checkout`, `actions/upload-artifact` | MIT | CI, pinned to exact commits |
