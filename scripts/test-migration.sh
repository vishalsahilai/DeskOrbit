#!/bin/bash
# Runs the real PaneHarbor 1.0.0, then DeskOrbit, and checks that data is copied and the original kept.
# It uses the normal data folders, so it only runs on disposable CI machines.
source "$(dirname "$0")/common.sh"
[[ -n "${CI:-}" ]] || fail "This test uses the real Library folder and runs only in CI"
work="$BUILD/migration-$$"; mkdir -p "$work"
curl -fsSL --retry 5 -o "$work/old.zip" "https://github.com/vishalsahilai/DeskOrbit/releases/download/v1.0.0/PaneHarbor-1.0.0-universal.zip"
ditto -x -k "$work/old.zip" "$work"
[[ -d "$BUILD/$APP_NAME.app" ]] || "$ROOT/scripts/build.sh"
support="$HOME/Library/Application Support"; old="$support/PaneHarbor/PaneHarbor.sqlite"; new="$support/DeskOrbit/DeskOrbit.sqlite"
[[ ! -e "$old" && ! -e "$new" ]] || fail "Data already exists"
run() { "$1" >/dev/null 2>&1 & local pid=$!; for _ in $(seq 60); do [[ -f "$2" ]] && break; sleep 0.5; done; sleep 4; kill "$pid"; wait "$pid" 2>/dev/null || true; [[ -f "$2" ]] || fail "$2 was not created"; }
run "$work/PaneHarbor.app/Contents/MacOS/PaneHarbor" "$old"
sqlite3 "$old" "INSERT INTO documents(kind,id,position,body) VALUES('state','migration-check',0,x'7b7d')"
run "$BUILD/$APP_NAME.app/Contents/MacOS/$APP_NAME" "$new"
for file in "$old" "$new"; do [[ "$(sqlite3 "$file" "SELECT count(*) FROM documents WHERE id='migration-check'")" == 1 ]] || fail "The record is missing from $file"; done
remove_generated "$work"
echo "Migration from PaneHarbor 1.0.0: OK"
