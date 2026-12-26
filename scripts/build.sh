#!/bin/bash
# Builds a universal release app at build/PaneHarbor.app, signed ad hoc.
source "$(dirname "$0")/common.sh"
APP="$BUILD/$APP_NAME.app"
mkdir -p "$BUILD"
remove_generated "${BUILD:?}/${APP_NAME:?}.app"
if have_xcode; then
  echo "Building $APP_NAME $VERSION with Xcode"
  xcodebuild build -project "$ROOT/PaneHarbor.xcodeproj" -scheme PaneHarbor -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath "$BUILD/DerivedData" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    > "$BUILD/build.log" 2>&1 || { grep -E "error:" "$BUILD/build.log" | sort -u | head -40; fail "Build failed. Full log: build/build.log"; }
  ditto "$BUILD/DerivedData/Build/Products/Release/$APP_NAME.app" "$APP"
else
  echo "Building $APP_NAME $VERSION with the Command Line Tools"
  one() {
    # Unchanged architectures are reused. Release builds in CI always start clean.
    local bin="$BUILD/release-$1/$APP_NAME"
    if [[ -f "$bin" && -z "$(find "$ROOT/Sources" "$ROOT/App/main.swift" "$ROOT/scripts/common.sh" "$ROOT/scripts/build.sh" -newer "$bin" -print -quit)" ]]; then return; fi
    compile_core "$1" "$BUILD/release-$1" -O -whole-module-optimization
    xcrun swiftc -sdk "$(clt_sdk)" -target "$1-apple-macosx$MIN_MACOS" -swift-version 5 -O -module-name PaneHarbor \
      -I "$BUILD/release-$1" -L "$BUILD/release-$1" -lPaneHarborCore -lsqlite3 -Xlinker -dead_strip -o "$BUILD/release-$1/$APP_NAME" "$ROOT/App/main.swift"
  }
  one arm64 > "$BUILD/build-arm64.log" 2>&1 & a=$!
  one x86_64 > "$BUILD/build-x86_64.log" 2>&1 & b=$!
  wait $a || { grep error: "$BUILD/build-arm64.log"; fail "The arm64 build failed"; }
  wait $b || { grep error: "$BUILD/build-x86_64.log"; fail "The x86_64 build failed"; }
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  lipo -create "$BUILD/release-arm64/$APP_NAME" "$BUILD/release-x86_64/$APP_NAME" -output "$APP/Contents/MacOS/$APP_NAME"
  number="$(sed -n 's/^ *CURRENT_PROJECT_VERSION: *"\([0-9]*\)".*/\1/p' "$ROOT/project.yml")"
  sed -e "s/\$(EXECUTABLE_NAME)/$APP_NAME/; s/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.vishalsahilai.paneharbor/; s/\$(MARKETING_VERSION)/$VERSION/; s/\$(CURRENT_PROJECT_VERSION)/$number/; s/\$(MACOSX_DEPLOYMENT_TARGET)/$MIN_MACOS/" \
    "$ROOT/App/Info.plist" > "$APP/Contents/Info.plist"
  cp "$ROOT/assets/artwork/AppIcon.icns" "$APP/Contents/Resources/"
  printf 'APPL????' > "$APP/Contents/PkgInfo"
fi
# Debug records contain the builder's folder names and are not needed at run time.
strip -S -x "$APP/Contents/MacOS/$APP_NAME"
# A Developer ID identity can be supplied; otherwise the app is signed ad hoc.
IDENTITY="${PANEHARBOR_SIGN_IDENTITY:--}"
flags=(--force --options runtime --sign "$IDENTITY"); [[ "$IDENTITY" == "-" ]] || flags+=(--timestamp)
codesign "${flags[@]}" "$APP"
codesign --verify --strict --deep "$APP"
for arch in arm64 x86_64; do lipo "$APP/Contents/MacOS/$APP_NAME" -verify_arch "$arch" || fail "The app has no $arch code"; done
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/$APP_NAME"))"
