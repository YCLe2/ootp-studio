#!/bin/bash
# Installing the editor must leave Steam's game alone: a changed executable makes Steam stop its next
# update with "Corrupt game files" (27.6.89 -> 27.6.90). Runs on a made-up home folder.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
STEAM="$T/home/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27"
APP="$STEAM/OOTP Baseball 27.app"; EXE="$APP/Contents/MacOS/OOTP Baseball 27"
RT="$T/home/Library/Application Support/OOTP27 Editor"
mkdir -p "$APP/Contents/MacOS" "$STEAM/data" "$T/bin" "$T/apps" "$RT"
printf '#!/bin/sh\necho "$@" >> "%s/launchctl"\n' "$T" > "$T/bin/launchctl"; chmod +x "$T/bin/launchctl"   # never the real agent
release() {   # a game build, signed as a bundle
    printf 'int main(void){return %s;}' "$1" > "$T/g.c"; clang "$T/g.c" -o "$EXE"
    plutil -create xml1 "$APP/Contents/Info.plist"; plutil -insert CFBundleExecutable -string "OOTP Baseball 27" "$APP/Contents/Info.plist"
    plutil -insert CFBundleIdentifier -string test.game "$APP/Contents/Info.plist"; plutil -insert CFBundleVersion -string "$1" "$APP/Contents/Info.plist"
    codesign -f -s - "$APP" 2>/dev/null
}
sum() { shasum "$EXE" | cut -c1-40; }
go() { HOME="$T/home" PATH="$T/bin:$PATH" EDITOR_APPS="$T/apps" "$@"; }
release 1; first=$(sum)
go zsh install/install.sh > "$T/out" || { cat "$T/out"; exit 1; }
[ "$(sum)" = "$first" ] || { echo "FAIL: the installer changed Steam's executable"; exit 1; }
codesign --verify "$APP" || { echo "FAIL: Steam's bundle no longer verifies"; exit 1; }
[ ! -e "$T/home/Library/LaunchAgents/com.ootp27editor.autostart.plist" ] || { echo "FAIL: auto-start installed"; exit 1; }
[ -d "$T/apps/OOTP Studio.app" ] || { echo "FAIL: no editor app"; exit 1; }
cmp "$EXE" "$RT/game/OOTP Baseball 27.app/Contents/MacOS/OOTP Baseball 27"
# an older install left the start script in Steam's bundle: installing again gives the game back
printf '#!/bin/zsh\n# OOTP27 Editor launcher\n' > "$EXE"
go zsh install/install.sh > "$T/out" || { cat "$T/out"; exit 1; }
[ "$(sum)" = "$first" ] || { echo "FAIL: the old start script was not taken out"; exit 1; }
# a game update reaches the copy the editor runs
release 2
go "$RT/OOTP27 Editor Updater.app/Contents/MacOS/OOTP27 Editor Updater" --sync-only >/dev/null
cmp "$EXE" "$RT/game/OOTP Baseball 27.app/Contents/MacOS/OOTP Baseball 27"
echo "PASS Steam's game untouched by install, old start script removed, updates followed"
