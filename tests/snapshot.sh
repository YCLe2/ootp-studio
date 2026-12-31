#!/bin/bash
# Every page of the editor app as a PNG, with made-up players: the app asks the game copy, started without a save.
# usage: snapshot.sh <output folder> [light]   (light: built dark, then switched, as the button does)
set -euo pipefail
cd "$(dirname "$0")/.."; . tests/live/isolate.sh; work=$(mktemp -d /private/tmp/ootp-snap.XXXXXXXX); isolate "$work"; mkdir "$work/data" "$work/shots"; mkdir -p "$1"
box_exec "$work" OOTP_EDITOR_PREFLIGHT=1 OOTP_EDITOR_SERVE=1 OOTP_EDITOR_DATA="$work/data" DYLD_INSERT_LIBRARIES="$PWD/build/ootp27-editor.dylib" "$ISO_GAME" > "$work/game.log" 2>&1 &
game=$!
boxed "$work" OOTP_EDITOR_THEME="${2:-dark}" OOTP_EDITOR_SNAPSHOT="$work/shots" OOTP_EDITOR_DATA="$work/data" "$PWD/build/OOTP Studio.app/Contents/MacOS/OOTP Studio"
wait $game; cp "$work/shots/"* "$1/"; ls "$1" | wc -l; rm -rf "$work"
