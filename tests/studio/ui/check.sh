#!/bin/bash
# Builds the app, and tests its state and windows against a pretend game.
# Usage: tests/studio/ui/check.sh [folder for pictures of the windows]
set -euo pipefail
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'wait; rm -rf "$tmp"' EXIT
tools/build-studio-app.sh "$tmp" >/dev/null & # at the same time as the test's own build
app=$!
. tools/studio-app-sources.sh
for file in "${studio_c[@]}" tests/studio/ui/game.c; do
    clang -std=c11 -Wall -Wextra -Werror -pedantic -mmacosx-version-min=14.0 -Isrc -Itests/studio/ui \
        -c "$file" -o "$tmp/$(basename "$file").o"
done
swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" \
    -Xcc -Isrc -import-objc-header tests/studio/ui/game.h \
    "${studio_swift[@]}" tests/studio/ui/main.swift "$tmp"/*.o -o "$tmp/ui"
wait $app
cmp src/studio/editor/catalog/fields.csv "$tmp/OOTP Studio.app/Contents/Resources/fields.csv"
"$tmp/ui" "$@"
