#!/bin/bash
# Shared helpers. Sourced by the other scripts.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/build"
APP_NAME="PaneHarbor"
VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([0-9.]*\)"\{0,1\}.*/\1/p' "$ROOT/project.yml" | head -1)"
MIN_MACOS="13.0"
fail() { echo "error: $*" >&2; exit 1; }
[[ -n "$VERSION" ]] || fail "MARKETING_VERSION was not found in project.yml"
have_xcode() { [[ -z "${PANEHARBOR_NO_XCODE:-}" ]] && xcodebuild -version >/dev/null 2>&1; }

# Without Xcode, SwiftUI's macro plugins are missing, so an SDK from before they were introduced is used.
clt_sdk() {
  local dir=/Library/Developer/CommandLineTools/SDKs sdk
  for sdk in 26.5 26 15.5 15.4 15.2 15 14.5 14; do
    [[ -d "$dir/MacOSX$sdk.sdk" ]] && { echo "$dir/MacOSX$sdk.sdk"; return; }
  done
  xcrun --show-sdk-path
}
sources() { find "$ROOT/Sources" -name '*.swift' | sort; }

# compile_core <arch> <outdir> [extra swiftc flags]
compile_core() {
  local arch=$1 out=$2; shift 2
  mkdir -p "$out"
  local files=(); while IFS= read -r f; do files+=("$f"); done < <(sources)
  xcrun swiftc -sdk "$(clt_sdk)" -target "$arch-apple-macosx$MIN_MACOS" -swift-version 5 -parse-as-library \
    -module-name PaneHarborCore -emit-library -static -emit-module -emit-module-path "$out/PaneHarborCore.swiftmodule" \
    -o "$out/libPaneHarborCore.a" "$@" "${files[@]}"
}

# The only way these scripts delete anything. Each path must resolve to an item inside this project's
# build/ or dist/ folder. Empty paths, "..", the folders themselves and links leading elsewhere are refused.
remove_generated() {
  local target parent name real_root
  real_root="$(cd "${ROOT:?}" && pwd -P)"
  [[ -f "$real_root/project.yml" ]] || fail "Not a PaneHarbor checkout: $real_root"
  for target in "$@"; do
    [[ -n "$target" ]] || fail "Refusing to delete an empty path"
    name="$(basename -- "$target")"
    [[ -n "$name" && "$name" != "." && "$name" != ".." && "$name" != "/" ]] || fail "Refusing to delete: $target"
    [[ -d "$(dirname -- "$target")" ]] || continue
    parent="$(cd "$(dirname -- "$target")" && pwd -P)"
    case "$parent/" in
      "${real_root:?}/build/"*|"${real_root:?}/dist/"*) rm -rf -- "${parent:?}/${name:?}" ;;
      *) fail "Refusing to delete outside build/ and dist/: $target" ;;
    esac
  done
}

# A debug build of the core shared by the tests, integration checks and screenshots. Rebuilt only when sources change.
TESTLIB="$BUILD/test"
test_core() {
  local lib="$TESTLIB/libPaneHarborCore.a" arch; arch="$(uname -m)"
  if have_xcode; then XCODE_SDK="$(xcrun --show-sdk-path)"; clt_sdk() { echo "$XCODE_SDK"; }; fi
  if [[ ! -f "$lib" || -n "$(find "$ROOT/Sources" "$ROOT/scripts/common.sh" -newer "$lib" -print -quit)" ]]; then
    compile_core "$arch" "$TESTLIB" -Onone -enable-testing -suppress-warnings || { remove_generated "$lib"; return 1; }
  fi
}
