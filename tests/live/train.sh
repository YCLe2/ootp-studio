#!/bin/bash
# Plays many seasons on a clone of one save, a few at a time in one game after another, for the networks to learn from.
# Every piece starts from what the one before it saved, so a piece that fails costs only itself: it is played once more, then the training stops.
# The user's own save is only read. usage: train.sh <save> <folder> <seasons> [seasons a piece]
set -uo pipefail
cd "$(dirname "$0")/../.."
save=$1 to=$2 want=$3 piece=${4:-5}; mkdir -p "$to"; dir=$(cd "$to" && pwd); done_file="$dir/seasons"; [[ -e "$done_file" ]] || echo 0 > "$done_file"; failed=0
while (( $(cat "$done_file") < want )); do
    have=$(cat "$done_file"); n=$(( want - have < piece ? want - have : piece )); out="$dir/piece-$(printf %03d "$have")-$failed"
    pgrep -x steam_osx > /dev/null || { echo "$(date '+%H:%M') Steam이 꺼져 있어 다시 켜요"; open -gj -a Steam; for ((i = 0; i < 60; i++)); do pgrep -x steam_osx > /dev/null && break; sleep 1; done; sleep 20; }   # without it the game stops at its first alert
    from=(); [[ ! -e "$dir/now" ]] || from=(PROBE_SAVES="$dir/now/saves" PROBE_DATA="$dir/now/data")
    env ${from[@]+"${from[@]}"} PROBE_KEEP="$dir" PROBE_YEARS=$n PROBE_SECONDS=$((600 + n * 600)) PROBE_GAME_SOURCE=tests/live/season-watch.c bash tests/live/ui-probe.sh "$save" "$out" tests/live/season-probe.m > "$out.log" 2>&1
    grep -hE 'PROBE (FAIL|season [0-9]|contracts)' "$out/app.log"; grep -h 'PROBE FAIL' "$out/editor.log"
    if grep -q '^kept ' "$out.log"; then echo $((have + n)) > "$done_file"; failed=0; echo "$(date '+%H:%M') $((have + n))/$want 시즌"; find "$dir" -maxdepth 1 -name 'before.*' -type d -exec rm -rf {} +
    else echo "$(date '+%H:%M') $((have + 1))번째 시즌부터 실패: $out"; (( ++failed < 2 )) || exit 1; fi
done
