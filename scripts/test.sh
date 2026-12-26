#!/bin/bash
# Runs the automated tests. Uses Xcode when it is installed, otherwise a small XCTest stand-in.
# Usage: scripts/test.sh [--ui]
source "$(dirname "$0")/common.sh"
if have_xcode; then
  only=(-only-testing:PaneHarborTests)
  [[ "${1:-}" == "--ui" ]] && only+=(-only-testing:PaneHarborUITests)
  mkdir -p "$BUILD"
  remove_generated "${BUILD:?}/Tests.xcresult"
  xcodebuild test -project "$ROOT/PaneHarbor.xcodeproj" -scheme PaneHarbor -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$BUILD/DerivedData" -resultBundlePath "$BUILD/Tests.xcresult" "${only[@]}" > "$BUILD/test.log" 2>&1 || {
      grep -E "error:|failed|Failing" "$BUILD/test.log" | head -60; fail "Tests failed. Full log: build/test.log"; }
  grep -E "Executed [0-9]+ tests" "$BUILD/test.log" | tail -1
  exit 0
fi
out="$BUILD/test"; arch="$(uname -m)"; mkdir -p "$out"
sdk="$(clt_sdk)"
flags=(-sdk "$sdk" -target "$arch-apple-macosx$MIN_MACOS" -swift-version 5)
# Each library is rebuilt only when one of its inputs is newer than the last successful build.
stale() { [[ ! -f "$1" ]] || [[ -n "$(find "${@:2}" -newer "$1" -name '*.s[wh]*' -print -quit)" ]]; }
shim_pid="" core_pid=""
if stale "$out/libXCTest.a" "$ROOT/scripts/xctest-shim"; then
  xcrun swiftc "${flags[@]}" -parse-as-library -module-name XCTest -emit-library -static -emit-module \
    -emit-module-path "$out/XCTest.swiftmodule" -o "$out/libXCTest.a" "$ROOT/scripts/xctest-shim/XCTest.swift" & shim_pid=$!
fi
test_core & core_pid=$!
[[ -z "$shim_pid" ]] || wait "$shim_pid" || { remove_generated "${out:?}/libXCTest.a"; fail "The test stand-in did not compile"; }
wait "$core_pid" || fail "The app did not compile"
names="$(grep -hoE 'func test[A-Za-z0-9]+\(\) async throws' "$ROOT"/PaneHarborTests/*.swift | sed -E 's/func (test[A-Za-z0-9]+).*/"\1WithCompletionHandler:"/' | paste -sd, -)"
printf 'import XCTest\nShim.throwingTests = [%s]\nShim.main()\n' "$names" > "$out/main.swift"
xcrun swiftc "${flags[@]}" -suppress-warnings -module-name PaneHarborTests -I "$out" -L "$out" -lPaneHarborCore -lXCTest -lsqlite3 \
  -o "$out/tests" "$out/main.swift" "$ROOT"/PaneHarborTests/*.swift "$ROOT"/TestSupport/*.swift
pids=()
for i in 0 1 2 3; do "$out/tests" --shard "$i/4" > "$out/shard-$i.log" 2>&1 & pids+=($!); done
status=0; for pid in "${pids[@]}"; do wait "$pid" || status=1; done
cat "$out"/shard-*.log
# A shard that crashed prints no summary, so the totals must add up to every test in the sources.
ran="$(sed -n 's/^Executed \([0-9]*\) tests.*/\1/p' "$out"/shard-*.log | paste -sd+ - | bc)"
expected="$(cat "$ROOT"/PaneHarborTests/*.swift | grep -cE 'func test[A-Za-z0-9]+\(')"
echo "Ran ${ran:-0} of $expected tests"
[[ "$ran" == "$expected" ]] || status=1
exit $status
