# Architecture

`Sources/` builds the static library `PaneHarborCore`. The app target adds only an entry point, an Info.plist and assets, so tests link the library without launching the app.

```
SwiftUI views, menu bar, panels
          │
       AppModel ── creates and connects everything, performs recipe actions
          │
  Feature managers ── Workspaces, Sessions, Clipboard, Groups, History, Parking, Recipes, Waiting
          │
  WindowService · Database · HotkeyCenter · PowerService · PermissionService
          │
  Protocols ── WindowSystem, PasteboardAccess, PowerAsserting, HotkeyRegistering, AppControlling …
          │
  macOS ── Accessibility, NSPasteboard, IOKit, Carbon hot keys, NSWorkspace
```

- **One path for window changes.** `WindowService.apply` changes windows, collects problems, and hands the result to history as one transaction. It remembers what it just did, so events caused by PaneHarbor are not mistaken for the user's.
- **Threads.** Managers run on the main actor. Accessibility calls run on the `AXWindowSystem` actor with a short timeout, so an unresponsive app cannot freeze the interface. SQLite has its own queue.
- **Finding windows again.** `WindowMatcher` scores app, document, identifier, title and overlap. Window numbers are never stored.
- **Events.** Windows are watched with `AXObserver`, files and processes with dispatch sources, and power with IOKit notifications. Observers exist only while a feature needs them. The clipboard has no change notification, so its counter is read every 0.35 to 2 seconds while capture or history is on, and not at all otherwise.
- **Storage.** One SQLite file holds JSON documents and encrypted clipboard rows. Migrations are transactional and are preceded by a backup when they rewrite data. A damaged file is set aside and the backup restored.
- **Coordinates** are global with a top-left origin, as in the Accessibility API.

Setting `PANEHARBOR_DATA_DIR` to a folder starts the app with a separate profile stored there.
