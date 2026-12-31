#!/bin/bash
# A test game must not be able to touch the real game, the installed copy or the saves: tries to erase stand-ins from inside.
set -euo pipefail
cd "$(dirname "$0")/.."; . tests/live/isolate.sh; work=$(mktemp -d /private/tmp/ootp-iso.XXXXXXXX); mkdir "$work/in"
isolate "$work/in"; mkdir "$work/precious"; echo keep > "$work/precious/file"; ln -s "$work/precious" "$work/in/home/link"
boxed "$work/in" /bin/rm -rf "$work/precious" 2>/dev/null && exit 1; boxed "$work/in" /bin/sh -c 'rm -rf "$HOME/link/"*' 2>/dev/null || true
[[ $(cat "$work/precious/file") == keep ]] || { echo "FAIL a boxed program erased a file outside"; exit 1; }
boxed "$work/in" /bin/rm -rf "$ISO_STEAM/data/stats"; [[ ! -e "$ISO_STEAM/data/stats" && -s "$HOME/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27/data/stats/historical_database.odb" ]]
rm -rf "$work"; echo "PASS a test game cannot write outside its own clone"
