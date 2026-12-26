#!/bin/bash
# Captures the real interface filled with fictional data. Usage: scripts/screenshots.sh [output folder]
source "$(dirname "$0")/common.sh"
out="$BUILD/screenshots-tool"; target="${1:-$BUILD/screenshots}"; arch="$(uname -m)"
mkdir -p "$out" "$target"
test_core
# SwiftUI opens windows only for a bundled app. The demo has its own identifier, so it shares nothing with the real app.
bundle="$out/PaneHarbor.app"; mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
sed -e "s/\$(EXECUTABLE_NAME)/PaneHarbor/; s/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.vishalsahilai.paneharbor.demo/; s/\$(MARKETING_VERSION)/$VERSION/; s/\$(CURRENT_PROJECT_VERSION)/1/; s/\$(MACOSX_DEPLOYMENT_TARGET)/14.0/" \
  "$ROOT/App/Info.plist" > "$bundle/Contents/Info.plist"
cp "$ROOT/assets/artwork/AppIcon.icns" "$bundle/Contents/Resources/"
xcrun swiftc -sdk "$(clt_sdk)" -target "$arch-apple-macosx14.0" -swift-version 5 -suppress-warnings -parse-as-library -module-name Screenshots \
  -I "$TESTLIB" -L "$TESTLIB" -lPaneHarborCore -lsqlite3 -o "$bundle/Contents/MacOS/PaneHarbor" "$ROOT/scripts/tools/Screenshots.swift" "$ROOT/TestSupport/FakeSystem.swift"
profile="$out/profile-$$"
PANEHARBOR_SCREENSHOTS="$target" PANEHARBOR_DATA_DIR="$profile" "$bundle/Contents/MacOS/PaneHarbor"
remove_generated "$profile"
