# Releasing

1. Set `MARKETING_VERSION` and increase `CURRENT_PROJECT_VERSION` in `project.yml`, then run `make project`.
2. Add a section for the version to `CHANGELOG.md`. It becomes the release notes.
3. Commit, push, and wait for CI to pass. Then run `scripts/release.sh`.

The script tests, builds and verifies, then pushes the tag. GitHub Actions checks the version, requires a successful CI run for the same commit, repeats the unit tests, builds, publishes the release, and downloads the published files to verify them. A failed step publishes nothing, and an existing release is never replaced. You can also push a tag such as `v1.0.1` yourself, or run the Release workflow by hand for an existing tag.

## Homebrew

Nothing to do. The [tap](https://github.com/vishalsahilai/homebrew-tap) checks for a new stable release every hour, tests it, and updates its cask. To update at once, run its **Update cask** workflow. GitHub pauses scheduled workflows after 60 days without activity in a repository; open the tap's Actions tab to turn it on again.

## Signing

Without credentials the app is signed ad hoc and the release notes say so. To sign and notarize in GitHub Actions, add these repository secrets:

| Secret | Content |
| --- | --- |
| `DEVELOPER_ID_P12` | Developer ID Application certificate, base64 |
| `DEVELOPER_ID_P12_PASSWORD` | Its password |
| `DEVELOPER_ID_IDENTITY` | For example `Developer ID Application: Name (TEAMID)` |
| `NOTARY_APPLE_ID`, `NOTARY_TEAM_ID`, `NOTARY_PASSWORD` | Notarization account and app-specific password |

Then set the repository variable `REQUIRE_NOTARIZATION` to `true`. A release without working signing then fails instead of being published ad hoc.

To sign on your own Mac, store a notary profile with `xcrun notarytool store-credentials`, and set `PANEHARBOR_SIGN_IDENTITY` and `PANEHARBOR_NOTARY_PROFILE` for `make build package`.
