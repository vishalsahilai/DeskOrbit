# Troubleshooting

**macOS says the app can't be opened.** See [Opening it the first time](INSTALLATION.md#opening-it-the-first-time).

**Window actions are unavailable although Accessibility is on.** Remove PaneHarbor from the Accessibility list with the minus button, then add it again. This is needed after updates.

**A window does not take the exact size.** The app limits its window size. Windows in full screen or in another Space, and some apps with custom windows, cannot be controlled.

**A window is not found after switching workspace.** If its title and position both changed, there may be nothing left to recognize it by. Open the workspace and choose **Update Arrangement**.

**A shortcut does nothing.** Look at **Keyboard Shortcuts**. A shortcut taken by macOS or another app is marked there.

**Copies do not reach the queue.** Check that capture is on, that the source window is in front when you copy, and that the app is not on the exclusion list. Private content is always ignored.

**Paste only copies.** The destination was not in front, a password field was active, or several lines were headed for a terminal. The message says which. The content is on your clipboard.

**Open at login does not stay on.** Move PaneHarbor to Applications, open it from there, and try again.

**The Mac sleeps during a waiting session.** Check whether battery settings paused keep-awake. Closing the lid and choosing Sleep always work.

**The data file was damaged.** PaneHarbor keeps the damaged file next to the new one in `~/Library/Application Support/PaneHarbor`.

Otherwise, [open an issue](https://github.com/vishalsahilai/PaneHarbor/issues) with **Help and About › Copy Diagnostics**.
