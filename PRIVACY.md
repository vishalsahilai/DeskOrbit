# Privacy

DeskOrbit has no network code. It has no account, analytics, advertising or update check. Links in Help open in your browser only when you click them.

## What is stored, and where

Everything is in `~/Library/Application Support/DeskOrbit` and the preferences file `~/Library/Preferences/com.vishalsahilai.deskorbit.plist`.

| Data | Stored | Removed by |
| --- | --- | --- |
| Workspaces, groups, recipes | Until you delete them | The feature's page |
| Window titles, positions and document addresses in layout history | 7 days or 100 changes by default | Settings › Layout history |
| Shelf and pinned files | References only, never copies | Removing the item. The file is not touched |
| Notes | Until you delete them | Editing or deleting the workspace or session |
| Clipboard history | **Off by default**. In memory only when on | Settings › Clipboard, expiry, or quitting |
| Saved clipboard history | Only if you turn on "Keep history after quitting" | The same settings |
| Queue and slots | In memory only | Quitting |

Saved clipboard items are encrypted with AES-GCM from Apple's CryptoKit. The key is kept in your login Keychain. Other data is not encrypted by DeskOrbit; FileVault protects it when the disk is locked.

If you used PaneHarbor 1.0.0, DeskOrbit copies its data once and leaves the original in `~/Library/Application Support/PaneHarbor`. [How to remove it](docs/INSTALLATION.md#moving-from-paneharbor)

## Clipboard protections

- Content marked concealed, transient or auto-generated is ignored. Password managers use these marks.
- Common password managers are excluded, and you can add any app.
- Nothing is recorded while a secure text field is active.
- macOS does not say which app copied something. DeskOrbit checks which app is in front, which is usually but not always the source.

## What it does not do

It does not record keystrokes, take continuous screenshots, or read window contents. If you turn on parking previews, one still image is taken when you park a window and is kept in memory only. Diagnostics never contain titles, paths, addresses or clipboard text, and are not sent anywhere.
