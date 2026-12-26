#!/bin/bash
# Confirms that remove_generated only deletes items inside build/ and dist/. Uses its own sample files.
source "$(dirname "$0")/common.sh"
box="$BUILD/safety-$$"; mkdir -p "$box/inside" "$ROOT/dist"
touch "$box/keep" "$box/inside/file"
ln -s "$ROOT/Sources" "$box/link"
refuses() { if (remove_generated "$1") 2>/dev/null; then fail "Should have refused: '$1'"; fi; }
refuses ""; refuses "/"; refuses "."; refuses ".."; refuses "$ROOT"; refuses "$BUILD"; refuses "$ROOT/dist"
refuses "$ROOT/README.md"; refuses "$HOME/nothing-here"; refuses "$BUILD/.."; refuses "$BUILD/../docs"; refuses "$box/link/nothing-here"
remove_generated "$box/inside"
[[ ! -e "$box/inside" && -e "$box/keep" ]] || fail "The wrong item was deleted"
remove_generated "$box"
[[ ! -e "$box" && -d "$ROOT/Sources" && -f "$ROOT/project.yml" ]] || fail "A link was followed"
echo "Deletion safety: OK"
