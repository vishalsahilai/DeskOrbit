# Installation

## Requirements

macOS 13 Ventura or later, on Apple Silicon or Intel.

## Install with Homebrew

```sh
brew tap vishalsahilai/deskorbit https://github.com/vishalsahilai/DeskOrbit.git
brew install --cask vishalsahilai/deskorbit/deskorbit
```

The first command is needed once. It tells Homebrew that this repository contains the cask.

| Task | Command |
| --- | --- |
| Upgrade | `brew update && brew upgrade --cask vishalsahilai/deskorbit/deskorbit` |
| Uninstall | `brew uninstall --cask vishalsahilai/deskorbit/deskorbit` |
| Uninstall and delete DeskOrbit's data | `brew uninstall --zap --cask vishalsahilai/deskorbit/deskorbit` |
| Remove the tap | `brew untap vishalsahilai/deskorbit` |

macOS still asks you to approve the app the first time.

## Install by hand

1. [Download DeskOrbit.dmg](https://github.com/vishalsahilai/DeskOrbit/releases/latest/download/DeskOrbit.dmg).
2. Open it and drag **DeskOrbit** to **Applications**.
3. Open DeskOrbit from Applications.

The ZIP contains the same app. Unzip it and move the app to Applications.

## Opening it the first time

The app is signed ad hoc. It is not signed with an Apple Developer ID and not notarized, so macOS blocks it the first time.

1. Try to open DeskOrbit, then close the message.
2. Open **System Settings › Privacy & Security** and scroll to **Security**.
3. Choose **Open Anyway** next to the message about DeskOrbit, and confirm.

Apple describes this in [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/mh40616/mac). You do not need to turn off any security feature. If you prefer, [build it yourself](BUILDING.md).

## Check the download

Download `SHA256SUMS.txt` to the same folder and run:

```sh
shasum -a 256 -c SHA256SUMS.txt --ignore-missing
```

## Update

Quit DeskOrbit and replace the app. Your data is kept. Because the app is signed ad hoc, macOS treats each version as a new app for permissions: remove DeskOrbit from the Accessibility list, then add it again. If you keep clipboard history after quitting, macOS may also ask to allow Keychain access.

## Moving from PaneHarbor

DeskOrbit was called PaneHarbor in version 1.0.0. macOS treats it as a new app.

1. Install and open DeskOrbit. On first launch it copies your workspaces, recipes, groups, history and settings from PaneHarbor. If you saved clipboard history, macOS asks to allow access to its key.
2. Allow Accessibility for DeskOrbit, and turn on **Open at login** again if you used it.
3. Quit PaneHarbor and move it to the Trash. If you installed it with Homebrew: `brew uninstall --cask vishalsahilai/tap/paneharbor`.

DeskOrbit never changes or deletes the old data. When you no longer need it, you can delete `~/Library/Application Support/PaneHarbor` and `~/Library/Preferences/com.vishalsahilai.paneharbor.plist` yourself.

## Uninstall

1. Turn off **Open at login** in Settings, then quit DeskOrbit.
2. Move the app to the Trash.
3. Optional: to remove your data as well, delete `~/Library/Application Support/DeskOrbit` and `~/Library/Preferences/com.vishalsahilai.deskorbit.plist`. If you saved clipboard history, also delete the item `com.vishalsahilai.deskorbit.clipboard` in Keychain Access.

Your own files are never stored inside DeskOrbit, so this does not affect them.
