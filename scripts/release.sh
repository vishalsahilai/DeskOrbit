#!/bin/bash
# Prepares a release.
#   scripts/release.sh                 Test, build, verify, then tag and push the version in project.yml
#   scripts/release.sh --check <tag>   Check that a tag matches the project and changelog
#   scripts/release.sh --notes <tag>   Print the release notes
source "$(dirname "$0")/common.sh"
notes() { awk -v v="## [$VERSION]" 'index($0, v)==1{on=1; next} /^## \[/{on=0} /^\[.*\]: /{on=0} on' "$ROOT/CHANGELOG.md"; }
check() {
  [[ "$1" == "v$VERSION" ]] || fail "Tag $1 does not match version $VERSION in project.yml"
  grep -q "MARKETING_VERSION = $VERSION;" "$ROOT/PaneHarbor.xcodeproj/project.pbxproj" || fail "Run xcodegen generate: the Xcode project has another version"
  [[ -n "$(notes | tr -d '[:space:]')" ]] || fail "CHANGELOG.md has no notes for $VERSION"
}
case "${1:-}" in
  --check) check "${2:?tag}"; echo "$2 is ready"; exit ;;
  --notes)
    [[ "${2:?tag}" == "v$VERSION" ]] || fail "Unexpected tag $2"
    notes
    [[ -n "${PANEHARBOR_NOTARY_PROFILE:-}" ]] || cat <<'NOTE'

### Opening the app for the first time

This build is signed ad hoc. It is **not** signed with an Apple Developer ID and **not** notarized, so macOS blocks it the first time. After trying to open it, go to **System Settings › Privacy & Security** and choose **Open Anyway**. Apple explains this in [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/mh40616/mac).
NOTE
    exit ;;
  "") ;;
  *) fail "Unknown option $1" ;;
esac
cd "$ROOT"
[[ "$(git branch --show-current)" == main ]] || fail "Release from the main branch"
[[ -z "$(git status --porcelain)" ]] || fail "Commit your changes first"
check "v$VERSION"
if git ls-remote --exit-code --tags origin "v$VERSION" >/dev/null; then fail "v$VERSION already exists on GitHub"; fi
scripts/test-safety.sh; scripts/test.sh; scripts/build.sh; scripts/package.sh; scripts/verify.sh
git push origin main; git tag -a "v$VERSION" -m "PaneHarbor $VERSION"; git push origin "v$VERSION"
echo "Pushed v$VERSION. GitHub Actions builds and publishes the release."
