#!/bin/bash
# Starts the game copy with the editor's engine on a clone of one save, in its own home folder, and has a test build of
# the editor app open every page against it. The game, its data and the save are clones and the sandbox refuses
# writes anywhere else (isolate.sh); nothing is installed.
# usage: ui-probe.sh <save name without .lg> <output folder> [probe source]
# PROBE_SAVES: a folder to take the save from instead of the game's own
# PROBE_DATA: a folder to take the editor's own data from instead of the installed one's
# PROBE_KEEP: a folder the save and the editor's data go to once the probe has had the game save them (season-probe.m)
# PROBE_TALKS=old: free agents are bargained with as before fa-2 (old-talks.c)
# PROBE_GAME_SOURCE: what runs inside the game instead of game-probe.c
set -euo pipefail
cd "$(dirname "$0")/../.."
# the game spells other letters than ASCII by code: 새 is \x01,c0c8\x01, 게임 is \x01,ac8c,c784\x01
raw=$(python3 -c 'import re, sys, unicodedata; print(re.sub(r"[^\x00-\x7f]+", lambda m: "\x01" + "".join(",%04x" % ord(c) for c in m.group()) + "\x01", unicodedata.normalize("NFC", sys.argv[1])))' "$1")
save=$1 out=$2 probe=${3:-tests/live/ui-probe.m}
mkdir -p "$out"; out=$(cd "$out" && pwd)
work=$(mktemp -d /private/tmp/ootp-ui.XXXXXXXX)
cp -R src install build.sh "$work/"
[[ "${PROBE_TALKS:-}" != old ]] || bash tests/live/old-talks.sh "$work"   # the bargaining before fa-2, to compare
cp "$probe" "$work/src/ui/Probe.m"
cp tests/live/load-save.m "$work/src/load-save.m"; cp "${PROBE_GAME_SOURCE:-tests/live/game-probe.c}" "$work/src/game-probe.c"; cat tests/live/asks-exhaust.c >> "$work/src/asks.c"; cat tests/live/season-winter.c >> "$work/src/season.c"
sed -i '' 's/^    uint8_t on = orig_monitor();/&  { extern void winter_tick(void); if (on \&\& !busy) winter_tick(); }/' "$work/src/season.c"; grep -q "busy) winter_tick" "$work/src/season.c"
sed -i '' 's/^        core_release_symbols();/        { extern void load_save(void); load_save(); }\n        core_release_symbols();/' "$work/src/main.m"
sed -i '' 's/^        keep_settings(data);/        { extern void ui_probe(void); ui_probe(); }/' "$work/src/app/App.m"
sed -i '' 's# src/main.m# src/load-save.m src/game-probe.c src/main.m#' "$work/build.sh"
sed -i '' 's/^const uint8_t \*contract_pending(/static const uint8_t *real_pending(/' "$work/src/contract.c"; cat tests/live/fake-offers.c >> "$work/src/contract.c"
grep -q real_pending\(const "$work/src/contract.c"; grep -q load_save "$work/src/main.m"; grep -q ui_probe "$work/src/app/App.m"; grep -q load-save "$work/build.sh"
(cd "$work" && ./build.sh > build.log 2>&1) || { grep -E "error|warning" "$work/build.log"; [[ -f "$work/build/ootp27-editor.dylib" && -x "$work/build/OOTP Studio.app/Contents/MacOS/OOTP Studio" ]]; }
. tests/live/isolate.sh; isolate "$work"
R="$HOME/Library/Application Support/OOTP27 Editor"; U="Application Support/Out of the Park Developments/OOTP Baseball 27"
home=$ISO_HOME; mkdir -p "$home/$U/saved_games" "$work/data"
for d in config help in_game_news online_data tables; do cp -Rc "$HOME/$U/$d" "$home/$U/"; done
cp -Rc "${PROBE_SAVES:-$HOME/$U/saved_games}/$save.lg" "$home/$U/saved_games/"
cp "$HOME/$U/saved_games/saved_games.dat" "$home/$U/saved_games/" 2>/dev/null || true
for f in settings.json block history records stove strategy trades; do [[ ! -e "${PROBE_DATA:-$R}/$f" ]] || cp -Rc "${PROBE_DATA:-$R}/$f" "$work/data/"; done
cd "$ISO_STEAM"
box_exec "$work" OOTP_PROBE_STEER="${PROBE_STEER:-}" SteamAppId=4045750 SteamGameId=4045750 OOTP_PROBE_SAVE="$raw.lg" OOTP_PROBE_OFFERS="$work/offers.txt" OOTP_PROBE_KEEP="${PROBE_KEEP:+$work/keep}" \
  OOTP_EDITOR_DATA="$work/data" DYLD_INSERT_LIBRARIES="$work/build/ootp27-editor.dylib" "$ISO_GAME" > "$out/game.log" 2>&1 &
pid=$!; echo "pid $pid work $work"
boxed "$work" OOTP_EDITOR_DATA="$work/data" OOTP_PROBE_GAME=$pid OOTP_PROBE_OFFERS="$work/offers.txt" OOTP_PROBE_KEEP="${PROBE_KEEP:+$work/keep}" perl -e 'alarm shift; exec { $ARGV[0] } @ARGV' "${PROBE_SECONDS:-240}" "$work/build/OOTP Studio.app/Contents/MacOS/OOTP Studio" > "$out/app.log" 2>&1 || echo "app exit $?"
kill $pid 2>/dev/null || true
for ((i = 0; i < ${PROBE_SECONDS:-240}; i++)); do kill -0 $pid 2>/dev/null || break; sleep 1; done
if kill -0 $pid 2>/dev/null; then echo "시간 초과: 시험 게임을 닫아요"; kill $pid; sleep 2; kill -9 $pid 2>/dev/null || true; fi
wait $pid || echo "exit $?"
cp "$work/data/editor.log" "$work/data/editor-app.log" "$out/" 2>/dev/null || true
find "$work/data" \( -name '*plays*' -o -name '*.deals' -o -name '*.seasons' -o -name '*.engine' \) -type f -exec cp {} "$out/" \;   # what the networks were shown and what they learned, and what was written down of the club
if [[ -n "${PROBE_KEEP:-}" && -e "$work/keep.saved" ]]; then   # whole or not at all
    mkdir -p "$PROBE_KEEP"; new=$(mktemp -d "$PROBE_KEEP/new.XXXXXX"); mkdir "$new/saves"
    cp -Rc "$home/$U/saved_games/$save.lg" "$new/saves/" && cp -Rc "$work/data" "$new/data" && { [[ ! -e "$PROBE_KEEP/now" ]] || mv "$PROBE_KEEP/now" "$PROBE_KEEP/before.${new##*.}"; } && mv "$new" "$PROBE_KEEP/now" && echo "kept $PROBE_KEEP/now"
fi
rm -rf "$work"
