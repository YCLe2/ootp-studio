#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
file="$PWD/build/ootp27-editor.dylib"
codesign --verify "$file"
out=$(mktemp -d)
clang -arch x86_64 -O2 tests/offline-preflight.c -o "$out/preflight"
"$out/preflight" "$file"
# The window belongs to the app alone: an engine that brought it along would put it back inside the game.
app="$PWD/build/OOTP Studio.app"; codesign --verify "$app"
nm "$app/Contents/MacOS/OOTP Studio" > "$out/app"; nm "$file" > "$out/engine"
for m in buildStove refreshStove pollStove analyzeStove: buildStoveReport showStove: stoveChanged buildStopgap compareAdditions:; do
    grep -Eq -- "-\\[Editor(\\([A-Za-z]+\\))? $m\\]" "$out/app" || { echo "FAIL missing Editor method $m"; exit 1; }
done
! grep -q -- "-\\[Editor" "$out/engine" || { echo "FAIL the game's library contains the editor window"; exit 1; }
echo "PASS editor window in the app, not in the game"
