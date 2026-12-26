#!/bin/bash
# Deletes generated files in build/ and dist/. Nothing else is touched.
source "$(dirname "$0")/common.sh"
shopt -s nullglob dotglob
for item in "${BUILD:?}"/* "${ROOT:?}"/dist/*; do remove_generated "$item"; done
echo "Cleaned build/ and dist/"
