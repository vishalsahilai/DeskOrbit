# Security

Report a vulnerability privately through [GitHub security advisories](https://github.com/vishalsahilai/PaneHarbor/security/advisories/new). Please do not open a public issue. The latest release is supported.

Relevant design choices:

- Recipes cannot run scripts. Files that can execute code are refused, including through symbolic links, and only `http`, `https` and `mailto` addresses open.
- Imported recipes are disabled until you review them. Imported settings cannot turn on clipboard recording or shorten the exclusion list.
- Pasting is simulated only after the chosen window is confirmed to be in front. Multi-line text is never pasted into a known terminal app, and Return is never pressed.
- The app uses the hardened runtime and asks for no entitlements.
