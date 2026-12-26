<p align="center"><img src="assets/artwork/logo.png" width="112" alt="DeskOrbit icon"></p>
<h1 align="center">DeskOrbit</h1>
<p align="center"><b>Switch tasks. Keep your place.</b></p>
<p align="center">
  <a href="https://github.com/vishalsahilai/DeskOrbit/releases/latest"><img src="https://img.shields.io/github/v/release/vishalsahilai/DeskOrbit?color=6366F1" alt="Latest release"></a>
  <a href="https://github.com/vishalsahilai/DeskOrbit/actions/workflows/ci.yml"><img src="https://github.com/vishalsahilai/DeskOrbit/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/vishalsahilai/DeskOrbit?color=6366F1" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-6366F1" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-6366F1" alt="Universal: Apple Silicon and Intel">
</p>
<p align="center"><a href="https://github.com/vishalsahilai/DeskOrbit/releases/latest/download/DeskOrbit.dmg"><img src="assets/artwork/download-button.png" width="320" alt="Download for macOS"></a></p>
<p align="center"><b>Install via Homebrew</b></p>

```sh
brew tap vishalsahilai/deskorbit https://github.com/vishalsahilai/DeskOrbit.git
brew install --cask vishalsahilai/deskorbit/deskorbit
```

<p align="center"><sub>Free and open source · macOS 13 or later · <a href="https://github.com/vishalsahilai/DeskOrbit/releases">View all releases</a></sub></p>

![DeskOrbit: Switch tasks. Keep your place.](assets/artwork/banner.png)

DeskOrbit is a free, native Mac app for people who move between projects all day. It remembers which apps, windows, files and notes belong to each task, puts them back when you return, and lets you undo changes to your window layout. It works offline, has no account, and is open source.

![Overview page with workspaces, notes and file shelf](assets/screenshots/overview.png)

## Features

| Feature | What it does | Needs Accessibility |
| --- | --- | --- |
| [Workspaces](#workspaces) | Apps, window positions, files, links and notes per project | For window positions |
| [Temporary Sessions](#temporary-sessions) | Pause a task, handle another, return | For windows |
| [Clipboard Bridge](#clipboard-bridge) | Collect copies from one window, paste them into another | For pasting |
| [Window Groups](#window-groups) | Arrange and move windows of different apps together | Yes |
| [Layout History](#layout-history) | Undo and redo window changes | Yes |
| [Window Parking](#window-parking) | Set windows aside at the screen edge | Yes |
| [Recipes](#recipes) | Run several steps with one action | For window steps |
| [Waiting Mode](#waiting-mode) | Watch apps, files and timers, and keep the Mac awake | No |

Each one can be turned off. [Full feature guide](docs/FEATURES.md)

### Workspaces

Switching a workspace opens its missing apps, moves windows to their saved places, and changes the notes, file shelf and clipboard collection. Nothing is ever quit.

![Workspace editor with a saved window arrangement](assets/screenshots/workspaces.png)

### Temporary Sessions

An interruption gets its own session. Your windows are minimized and come back exactly where they were. Sessions can be nested, and you return one level at a time.

![Two nested sessions](assets/screenshots/temporary-sessions.png)

### Clipboard Bridge

Copy several values, review and reorder them, and paste them one by one or as lines, tab-separated cells or CSV. DeskOrbit checks that the right window is in front before it pastes.

![Clipboard queue with values assigned to columns](assets/screenshots/clipboard-bridge.png)

### Window Groups

Apply a layout to windows from any apps, swap them, scale them, or let them move together.

![A window group with three windows](assets/screenshots/window-groups.png)

### Layout History

See each change before and after, and restore either one.

![Layout history with a before and after preview](assets/screenshots/layout-history.png)

### Window Parking

Parked windows are minimized and listed in a small panel at the screen edge. They can return by themselves after a set time.

![Parked windows and panel options](assets/screenshots/window-parking.png)

### Recipes

Build a routine from 23 kinds of steps. Start it by hand, with a shortcut, on a schedule, or when an app opens. No scripting.

![Recipe editor](assets/screenshots/recipes.png)

### Waiting Mode

Wait for an app, process, file, download or timer. Keep-awake respects your battery limits and always ends.

![Waiting sessions](assets/screenshots/waiting-mode.png)

### Menu bar

Everything important is also in the menu bar, and DeskOrbit keeps working when its window is closed.

<p><img src="assets/screenshots/menu-bar.png" width="250" alt="Menu bar menu"> <img src="assets/screenshots/clipboard-queue.png" width="300" alt="Floating clipboard queue"> <img src="assets/screenshots/parking-panel.png" width="250" alt="Parking panel"></p>

<details><summary>More screenshots: dark mode, settings, shortcuts and setup</summary>

![Overview in dark mode](assets/screenshots/overview-dark.png)
![Recipe editor in dark mode](assets/screenshots/recipes-dark.png)
![Settings](assets/screenshots/settings.png)
![Keyboard shortcuts](assets/screenshots/shortcuts.png)
![Welcome page](assets/screenshots/onboarding.png)
</details>

Screenshots show the real app with fictional data.

## Install

| Way | Best for | Updates |
| --- | --- | --- |
| **[Direct download](https://github.com/vishalsahilai/DeskOrbit/releases/latest/download/DeskOrbit.dmg)** | Most people. Open the DMG and drag DeskOrbit to Applications | Download the new version |
| **Homebrew** | People who already use [Homebrew](https://brew.sh). It installs the same DMG and checks its checksum | `brew upgrade --cask vishalsahilai/deskorbit/deskorbit` |
| **[From source](#build-from-source)** | Developers who want to read or change the code | `git pull`, then build again |

There is also a [ZIP](https://github.com/vishalsahilai/DeskOrbit/releases/latest/download/DeskOrbit.zip) and a [checksum file](https://github.com/vishalsahilai/DeskOrbit/releases/latest/download/SHA256SUMS.txt). The Homebrew commands are at the [top of this page](#deskorbit).

### Opening it the first time

> **Signing status:** the app is signed ad hoc. It is not signed with an Apple Developer ID and not notarized, so macOS blocks it the first time, however you install it. After trying to open it, go to **System Settings › Privacy & Security** and choose **Open Anyway**. Apple explains this in [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/mh40616/mac).

### Compatibility

The app is universal and built for macOS 13 and later. It has been run on macOS 26 and 27. Unit tests pass on Apple Silicon and Intel; window control has been tested on Apple Silicon only. [What has been tested](docs/TESTING.md)

[Checksums, updating, uninstalling and moving from PaneHarbor](docs/INSTALLATION.md)

## First launch

A short setup lets you choose features, allow window control, review shortcuts and create a workspace. You can skip it.

**Accessibility** is the one permission most features need, because macOS offers no other way to move other apps' windows. Screen Recording and notifications are optional. [All permissions](docs/PERMISSIONS.md)

## Shortcuts

| Action | Keys | Action | Keys |
| --- | --- | --- | --- |
| Open DeskOrbit | ⌃⌥O | Park window | ⌃⌥P |
| Workspace 1 to 9 | ⌃⌥1 to 9 | Restore parked windows | ⌃⌥U |
| Previous workspace | ⌃⌥0 | Undo layout | ⌃⌥Z |
| Start session | ⌃⌥T | Redo layout | ⌃⌥⇧Z |
| Return from session | ⌃⌥R | Paste next queue item | ⌃⌥V |

All of them can be changed. [Complete list](docs/KEYBOARD_SHORTCUTS.md)

## Examples

**Workspaces**
- *Coding*: editor on the left, browser and terminal on the right, project folder pinned, keep-awake on
- *University*: lecture PDF beside notes, course links, a 50-minute timer
- *Business*: mail and calendar side by side, with its own notes and clipboard collection

**Recipes**
- *Start Coding*: open Terminal and Safari, wait for Safari, split the screen, keep the Mac awake for two hours
- *Presentation Mode*: start a session so other windows are minimized, keep the Mac awake
- *Finish Work*: every weekday at 17:30, stop keep-awake and restore parked windows

These recipes are included as templates you can edit.

## Privacy

DeskOrbit has no network code, account, analytics or AI. Data stays in your Library folder. Clipboard history is off by default, skips passwords and other private content, and is encrypted if you choose to keep it. [Privacy details](PRIVACY.md)

## Performance

Measured on an Apple M4 with macOS 27.3.1, with all features on and the window open: **0.18% CPU** when idle, averaged over 60 seconds, **59 MB** of memory, and no network connections. The app is under 7 MB. [Method and limits](docs/PERFORMANCE.md)

## Build from source

```sh
git clone https://github.com/vishalsahilai/DeskOrbit.git
cd DeskOrbit
make build && open build/DeskOrbit.app
```

Xcode or the Command Line Tools are enough. [Building](docs/BUILDING.md) · [Architecture](docs/ARCHITECTURE.md) · [Testing](docs/TESTING.md)

## Questions

**Is it really free?** Yes. There is no paid version, trial or limit.

**Does each workspace have a separate clipboard?** Each has its own collection inside DeskOrbit. macOS itself has a single clipboard that every app shares.

**Does it manage Spaces?** No. Apple provides no public way to do so. Windows are restored in the current Space.

**What if DeskOrbit quits while windows are parked?** They are normal minimized windows, so they stay in the Dock.

**Can it keep a MacBook awake with the lid closed?** No. It prevents idle sleep only.

**Can it recover unsaved work?** No. It restores window positions, not document contents.

More help: [Troubleshooting](docs/TROUBLESHOOTING.md)

## Known limitations

- Windows in full screen or another Space, and some apps with custom windows, cannot be controlled.
- Some apps limit their window size. DeskOrbit takes the closest size and says so.
- macOS does not report which app copied something, so the source is judged by the window in front.
- DeskOrbit was called PaneHarbor in version 1.0.0. [Moving from PaneHarbor](docs/INSTALLATION.md#moving-from-paneharbor)
- After each update, Accessibility must be allowed again, because the app has no Developer ID.
- Parking previews need macOS 14. The interface is in English only.
- See [Testing](docs/TESTING.md) for what has and has not been checked on real hardware.

## Roadmap

Ideas under consideration, not promises: more languages, layout presets with adjustable proportions, and a notarized build. Suggestions are welcome in [issues](https://github.com/vishalsahilai/DeskOrbit/issues).

## Contributing and license

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). Changes are listed in the [changelog](CHANGELOG.md) and [releases](https://github.com/vishalsahilai/DeskOrbit/releases).

Released under the [MIT License](LICENSE). Made by **Vishal Sahil**: [GitHub](https://github.com/vishalsahilai) · [Website](https://vishalsahilai.vercel.app)
