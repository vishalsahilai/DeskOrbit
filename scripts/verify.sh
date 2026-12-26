#!/bin/bash
# Checks the packages in dist/ (or the folder given as the first argument).
source "$(dirname "$0")/common.sh"
DIST="$(cd "${1:-$ROOT/dist}" && pwd)"; NAME="$APP_NAME-$VERSION-universal"
WORK="$BUILD/verify-$$"; MOUNT="$WORK/volume"; mkdir -p "$MOUNT"; pid=""
cleanup() {
  [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true
  hdiutil detach -quiet "$MOUNT" 2>/dev/null || true
  # Never delete while the image is still mounted.
  if mount | grep -qF "$MOUNT"; then echo "warning: $MOUNT is still mounted" >&2; else remove_generated "${BUILD:?}/verify-$$"; fi
}
trap cleanup EXIT
(cd "$DIST" && shasum -a 256 -c SHA256SUMS.txt)
no_personal_paths() {
  local hits; hits="$(grep -rlaE '/Users/[A-Za-z0-9_-]+/' "$@" 2>/dev/null || true)"
  [[ -z "$hits" ]] || fail "A personal path is embedded in: $hits"
}
check() {
  local app=$1 bin="$1/Contents/MacOS/$APP_NAME" info="$1/Contents/Info.plist"
  [[ -x "$bin" ]] || fail "No executable in $app"
  [[ "$(lipo -archs "$bin" | tr ' ' '\n' | sort | paste -sd' ' -)" == "arm64 x86_64" ]] || fail "The app is not universal"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$VERSION" ]] || fail "The app version does not match $VERSION"
  [[ "$(plutil -extract CFBundleIdentifier raw "$info")" == com.vishalsahilai.paneharbor ]] || fail "Unexpected bundle identifier"
  codesign --verify --strict --deep "$app"
  no_personal_paths "$app"
  # Every linked library must come with macOS.
  local extra; extra="$(otool -L "$bin" | awk '/^\t/{print $1}' | grep -vE '^(/usr/lib/|/System/Library/)' || true)"
  [[ -z "$extra" ]] || fail "Unexpected libraries: $extra"
}
hdiutil verify -quiet "$DIST/$NAME.dmg"
hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$MOUNT" "$DIST/$NAME.dmg"
[[ -L "$MOUNT/Applications" ]] || fail "The DMG has no Applications shortcut"
check "$MOUNT/$APP_NAME.app"; no_personal_paths "$MOUNT/.DS_Store"; echo "DMG: OK"
ditto -x -k "$DIST/$NAME.zip" "$WORK/zip"; check "$WORK/zip/$APP_NAME.app"; echo "ZIP: OK"
echo "Signing: $(codesign -dv --verbose=2 "$WORK/zip/$APP_NAME.app" 2>&1 | grep -E '^(Signature|Authority)' | head -1)"
if xcrun stapler validate -q "$WORK/zip/$APP_NAME.app" >/dev/null 2>&1; then echo "Notarized: yes"; else echo "Notarized: no"; fi
# Launch the packaged copy with an isolated profile and confirm that it keeps running.
launch() {
  PANEHARBOR_DATA_DIR="$WORK/profile" "$@" > "$WORK/launch.log" 2>&1 & pid=$!
  for _ in $(seq 40); do [[ -f "$WORK/profile/PaneHarbor.sqlite" ]] && break; sleep 0.5; done
  sleep 3
  kill -0 "$pid" 2>/dev/null || { cat "$WORK/launch.log"; pid=""; fail "The packaged app did not stay open"; }
  [[ -f "$WORK/profile/PaneHarbor.sqlite" ]] || fail "The packaged app did not create its database"
  kill "$pid"; wait "$pid" 2>/dev/null || true; pid=""
  remove_generated "${WORK:?}/profile"
}
bin="$WORK/zip/$APP_NAME.app/Contents/MacOS/$APP_NAME"
launch "$bin"; echo "Launch on $(uname -m): OK"
if [[ "$(uname -m)" == arm64 ]] && arch -x86_64 /usr/bin/true 2>/dev/null; then launch arch -x86_64 "$bin"; echo "Launch of Intel code under Rosetta: OK"; fi
