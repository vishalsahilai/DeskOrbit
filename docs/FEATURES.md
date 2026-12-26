# Features

Each feature can be turned off in Settings. A feature that is off runs nothing in the background and keeps its data.

## Workspaces

A workspace holds apps, saved window positions, pinned files and folders, links, a file shelf, notes, and a clipboard collection. It can have a shortcut, keep the Mac awake, start a timer, hide other apps, and list related recipes.

**Switching** saves the positions of the workspace you leave, changes the notes, shelf and clipboard collection, opens missing apps, and moves windows to their saved places. Nothing is ever quit.

Windows are recognized by app, document, title, and position together, so renamed or reopened windows are usually found. If a display is missing or has a different size, positions are scaled to fit.

## Temporary Sessions

Start a session when you are interrupted. PaneHarbor remembers the desktop and minimizes the other windows, except those of apps you choose. Sessions can be nested. **Return to Previous** goes back one level and **Return Here** goes back to the start.

Returning restores positions, brings back only the windows the session minimized, and leaves new windows open. Each session has its own notes, shelf and clipboard collection, which are removed when it ends. You can save a session as a workspace first. If PaneHarbor quits unexpectedly, it asks what to do next time and moves nothing by itself.

## Clipboard Bridge

1. Choose a source and a destination window, then start capture.
2. Copy in the source window as usual. Each copy joins the queue.
3. Reorder, edit or delete items, then paste them one at a time or together.

Output can be lines, tab-separated columns or rows, CSV, a custom delimiter, plain text, or formatted text. Add column names to assign values to spreadsheet columns. **Copy Combined** works with any app and is the most reliable way into a spreadsheet.

Before pasting, PaneHarbor confirms that the destination window is in front. If anything is unclear, it copies the content and tells you. It never presses Return and never pastes several lines into a known terminal app.

**History** is optional and off by default. **Slots** hold nine items until you quit; slots 1 to 5 can have shortcuts.

## Window Groups

Group two or more windows from any apps. Activate, minimize or restore them together, swap two windows, scale the group, or move it to the next display. Layouts: left and right, top and bottom, three columns, four quadrants, main with sidebar, main with two stacked, equal grid, and your own saved arrangement.

**Move together** and **Resize together** are optional. Groups last until you quit unless you choose **Keep after quitting**.

## Layout History

Every change made by PaneHarbor becomes one entry, however many windows it affects. Undo, redo, or open an entry to compare before and after. You can also record windows you move yourself; one drag becomes one entry. History covers window positions, not document contents.

## Window Parking

Parking minimizes a window and lists it in a small panel at any screen edge. Restoring returns it to its position or into a layout. Windows can have a category, a shortcut and an automatic return time. Parked windows are ordinary minimized windows, so they stay reachable in the Dock even if PaneHarbor is not running.

Previews are optional, need macOS 14 and Screen Recording permission, and use one still image taken when you park.

## Recipes

A recipe is a list of steps: open apps, files, folders and links; switch workspaces; start or end sessions; arrange, move, minimize, restore and park windows; start timers and keep-awake; choose a clipboard collection or shelf; show a notification; wait; and restore the previous layout.

Run recipes by hand, with a shortcut, on a schedule, or when a workspace becomes active or an app opens or quits. Preview shows what will happen. A recipe can stop or continue after an error and can undo completed steps that are reversible. Recipes cannot start themselves in a loop and cannot run scripts. Imported recipes stay off until you allow them.

## Waiting Mode

Wait for an app to quit, a process to exit, a file to appear, reach a size or stop changing, a download to settle, a timer, or your own confirmation. Several sessions can run at once.

Each session can keep the Mac or display awake, park a window and restore it later, switch workspace, and notify you. Keep-awake can pause below a battery level or without power, and every session has a time limit you can change. A cup in the menu bar shows when the Mac is being kept awake.

PaneHarbor reports what it observed, such as "the file did not change for 10 s". That does not prove a task succeeded.
