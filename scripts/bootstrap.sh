#!/bin/bash
# Checks that this Mac can build DeskOrbit. Installs nothing.
source "$(dirname "$0")/common.sh"
[[ "$(uname -s)" == Darwin ]] || fail "DeskOrbit builds on macOS only"
xcrun --find swiftc >/dev/null 2>&1 || fail "Install Xcode, or run: xcode-select --install"
if have_xcode; then echo "Building with $(xcodebuild -version | sed -n 1p)"
else echo "Xcode was not found. Builds use the Command Line Tools; UI tests need Xcode."; fi
[[ -d "$ROOT/DeskOrbit.xcodeproj" ]] || fail "DeskOrbit.xcodeproj is missing from this checkout"
echo "Ready to build DeskOrbit $VERSION"
