#!/bin/bash
# Creates the DMG, ZIP and checksums in dist/ from build/PaneHarbor.app.
source "$(dirname "$0")/common.sh"
APP="$BUILD/$APP_NAME.app"; DIST="$ROOT/dist"; NAME="$APP_NAME-$VERSION-universal"
[[ -d "$APP" ]] || fail "Run scripts/build.sh first"
mkdir -p "$DIST"
remove_generated "${DIST:?}/${NAME:?}.dmg" "${DIST:?}/${NAME:?}.zip" "${DIST:?}/SHA256SUMS.txt"
notarize() { xcrun notarytool submit "$1" --keychain-profile "$PANEHARBOR_NOTARY_PROFILE" --wait; }
if [[ -n "${PANEHARBOR_NOTARY_PROFILE:-}" ]]; then
  [[ "${PANEHARBOR_SIGN_IDENTITY:-}" == "Developer ID Application"* ]] || fail "Notarization needs PANEHARBOR_SIGN_IDENTITY to name a Developer ID Application certificate"
  ditto -c -k --keepParent "$APP" "$BUILD/notarize.zip"; notarize "$BUILD/notarize.zip"; xcrun stapler staple "$APP"
fi
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/$NAME.zip"

STAGE="$BUILD/dmg"; RW="$BUILD/$NAME-rw.dmg"; MOUNT="$BUILD/dmg-mount-$$"
remove_generated "${BUILD:?}/dmg" "${BUILD:?}/${NAME:?}-rw.dmg"
mkdir -p "$STAGE/.background" "$MOUNT"
ditto "$APP" "$STAGE/$APP_NAME.app"; ln -s /Applications "$STAGE/Applications"
art="$ROOT/assets/artwork"
tiffutil -cathidpicheck "$art/dmg-background.png" "$art/dmg-background@2x.png" -out "$STAGE/.background/background.tiff" >/dev/null 2>&1
cp "$art/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
# The window layout is prepared by scripts/tools/dmg_layout.py, so packaging needs no Finder automation.
cp "$art/dmg-layout.bin" "$STAGE/.DS_Store"
for try in 1 2 3; do
  hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW" && break
  [[ $try == 3 ]] && fail "The disk image could not be created"; sleep 3
done
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$MOUNT" "$RW"
# Sets the "has custom icon" flag on the volume.
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$MOUNT"
hdiutil detach -quiet "$MOUNT" || { sleep 3; hdiutil detach -quiet -force "$MOUNT"; }
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DIST/$NAME.dmg"
rmdir "$MOUNT" 2>/dev/null || true
remove_generated "${BUILD:?}/dmg" "${BUILD:?}/${NAME:?}-rw.dmg"
if [[ -n "${PANEHARBOR_NOTARY_PROFILE:-}" ]]; then
  codesign --force --timestamp --sign "$PANEHARBOR_SIGN_IDENTITY" "$DIST/$NAME.dmg"; notarize "$DIST/$NAME.dmg"; xcrun stapler staple "$DIST/$NAME.dmg"
fi
(cd "$DIST" && shasum -a 256 "$NAME.dmg" "$NAME.zip" > SHA256SUMS.txt)
ls -lh "$DIST" | awk 'NR>1{print $5, $9}'
