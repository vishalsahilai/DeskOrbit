#!/bin/bash
# Renders the icon set, ICNS file, logo, banner and DMG background from the drawing code.
source "$(dirname "$0")/common.sh"
mkdir -p "$BUILD"
xcrun swiftc -sdk "$(clt_sdk)" -swift-version 5 -parse-as-library -o "$BUILD/generate-assets" \
  "$ROOT/scripts/tools/GenerateAssets.swift" "$ROOT/Sources/DesignSystem/BrandMark.swift"
"$BUILD/generate-assets" "$ROOT"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$ROOT/assets/artwork/AppIcon.icns"
echo "Assets written to App/Assets.xcassets and assets/artwork"
