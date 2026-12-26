# Permissions

| Permission | Needed for | Without it |
| --- | --- | --- |
| Accessibility | Moving, resizing, minimizing and finding other apps' windows; pressing ⌘V when you ask to paste | You can edit everything. Window actions explain what is missing, and paste actions copy instead |
| Screen Recording | Optional parking previews, macOS 14 or later | Icons and titles are shown |
| Notifications | Timers, waiting sessions and recipe messages. Requested on first use | Results appear in the app |
| Paste from other apps | Recent macOS versions may ask when an app reads the clipboard | Capture and history cannot read copies |

PaneHarbor does not ask for Full Disk Access, Input Monitoring, Automation, camera, microphone, contacts or location.

## Accessibility

Open **System Settings › Privacy & Security › Accessibility** and turn on PaneHarbor. The app notices the change by itself. If it is on but does not work, for example after an update, remove PaneHarbor with the minus button and add it again.

Accessibility is a broad permission: macOS has no narrower one for window control. The code that uses it is in [AXWindowSystem.swift](../Sources/Services/AXWindowSystem.swift) and [PasteboardService.swift](../Sources/Services/PasteboardService.swift).
