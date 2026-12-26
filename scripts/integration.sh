#!/bin/bash
# Tests real window control with disposable TextEdit documents. Exit status 2 means it was skipped.
source "$(dirname "$0")/common.sh"
out="$BUILD/integration"; arch="$(uname -m)"; folder="$out/files-$$"; mkdir -p "$folder"
test_core
xcrun swiftc -sdk "$(clt_sdk)" -target "$arch-apple-macosx$MIN_MACOS" -swift-version 5 -suppress-warnings -module-name IntegrationTests \
  -I "$TESTLIB" -L "$TESTLIB" -lPaneHarborCore -lsqlite3 -o "$out/integration" "$ROOT/IntegrationTests/main.swift"
status=0; PANEHARBOR_TEST_FOLDER="$folder" "$out/integration" || status=$?
remove_generated "${out:?}/files-$$"
exit $status
