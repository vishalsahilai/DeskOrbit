# Installation

## Requirements

macOS 13 Ventura or later, on Apple Silicon or Intel.

## Install with Homebrew

```sh
brew install --cask vishalsahilai/tap/paneharbor
```

| Task | Command |
| --- | --- |
| Upgrade | `brew upgrade --cask vishalsahilai/tap/paneharbor` |
| Uninstall | `brew uninstall --cask vishalsahilai/tap/paneharbor` |
| Uninstall and delete PaneHarbor's data | `brew uninstall --zap --cask vishalsahilai/tap/paneharbor` |

The [tap](https://github.com/vishalsahilai/homebrew-tap) installs the same DMG as below and checks its checksum. macOS still asks you to approve the app the first time.

## Install by hand

1. Download the DMG from the [latest release](https://github.com/vishalsahilai/PaneHarbor/releases/latest).
2. Open it and drag **PaneHarbor** to **Applications**.
3. Open PaneHarbor from Applications.

The ZIP contains the same app. Unzip it and move the app to Applications.

## Opening it the first time

The app is signed ad hoc. It is not signed with an Apple Developer ID and not notarized, so macOS blocks it the first time.

1. Try to open PaneHarbor, then close the message.
2. Open **System Settings › Privacy & Security** and scroll to **Security**.
3. Choose **Open Anyway** next to the message about PaneHarbor, and confirm.

Apple describes this in [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/mh40616/mac). You do not need to turn off any security feature. If you prefer, [build it yourself](BUILDING.md).

## Check the download

Download `SHA256SUMS.txt` to the same folder and run:

```sh
shasum -a 256 -c SHA256SUMS.txt --ignore-missing
```

## Update

Quit PaneHarbor and replace the app. Your data is kept. Because the app is signed ad hoc, macOS treats each version as a new app for permissions: remove PaneHarbor from the Accessibility list, then add it again. If you keep clipboard history after quitting, macOS may also ask to allow Keychain access.

## Uninstall

1. Turn off **Open at login** in Settings, then quit PaneHarbor.
2. Move the app to the Trash.
3. Optional: to remove your data as well, delete `~/Library/Application Support/PaneHarbor` and `~/Library/Preferences/com.vishalsahilai.paneharbor.plist`. If you saved clipboard history, also delete the item `com.vishalsahilai.paneharbor.clipboard` in Keychain Access.

Your own files are never stored inside PaneHarbor, so this does not affect them.
