#!/bin/bash
# Regenerates assets/artwork/dmg-layout.bin. Needed only when the disk image design changes.
# Requires: python3 -m venv build/venv && build/venv/bin/pip install ds_store mac_alias
source "$(dirname "$0")/common.sh"
art="$ROOT/assets/artwork"; image="$BUILD/layout.dmg"; mount="/Volumes/$APP_NAME"
[[ -x "$BUILD/venv/bin/python" ]] || fail "Create build/venv first (see the comment in this script)"
remove_generated "${BUILD:?}/layout.dmg"
# The layout records its mount path, so the standard location is used instead of a personal folder.
[[ ! -e "$mount" ]] || fail "Eject $mount first"
hdiutil create -quiet -size 10m -fs HFS+ -volname "$APP_NAME" "$image"
hdiutil attach -quiet -nobrowse -noautoopen "$image"
trap 'hdiutil detach -quiet "$mount" || true' EXIT
mkdir "$mount/.background"
tiffutil -cathidpicheck "$art/dmg-background.png" "$art/dmg-background@2x.png" -out "$mount/.background/background.tiff" >/dev/null 2>&1
"$BUILD/venv/bin/python" "$ROOT/scripts/tools/dmg_layout.py" "$mount" "$art/dmg-layout.bin"
echo "Wrote assets/artwork/dmg-layout.bin"
