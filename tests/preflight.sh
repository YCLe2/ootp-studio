#!/bin/bash
# The editor's own checks inside a clone of the game, without a save: exit 0 when everything passes; a crash gives its signal.
cd "$(dirname "$0")/.."; . tests/live/isolate.sh; work=$(mktemp -d /private/tmp/ootp-pre.XXXXXXXX); isolate "$work" || exit 1; mkdir "$work/data"
boxed "$work" OOTP_EDITOR_PREFLIGHT=1 OOTP_EDITOR_DATA="$work/data" DYLD_INSERT_LIBRARIES="$PWD/build/ootp27-editor.dylib" "$ISO_GAME" 2>&1 | grep -E "모두 통과|실패"
code=${PIPESTATUS[0]}; rm -rf "$work"; exit "$code"
