# Sourced by every script that starts a game. A test game erased the installed game copy and, through the copy's data
# link, Steam's whole data folder (2026-12-28), so a test never gets a path to the real ones:
#   isolate <work>              clones the game with its data into <work>/home (APFS clones) and writes the sandbox rules
#   boxed <work> <command ...>  checks the clone again, then runs a command that can write in <work> and nowhere else that matters
# When the game quits it empties its temp folder, and its own folder when it finds none (plan/02-pipeline/isolation.txt).
# So the clone has the cache folder the game looks for, a spare temp folder beside the game, no data link, and rules that
# refuse every write in the game's folders. isolate fails, and no command may start, unless all of that holds.
BOX_PY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/box.py
isolate() {
    local work steam real here temp; work=$(cd "$1" && pwd -P) || return 1
    steam="$HOME/Library/Application Support/Steam/steamapps"; real="$steam/common/Out of the Park Baseball 27"
    case "$work" in *[\"\\]*) echo "작업 폴더 이름에 쓸 수 없는 글자가 있어요"; return 1;; esac
    ISO_HOME="$work/home"; ISO_R="$ISO_HOME/Library/Application Support/OOTP27 Editor"; ISO_STEAM="$ISO_HOME/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27"
    ISO_GAME="$ISO_R/game/OOTP Baseball 27.app/Contents/MacOS/OOTP Baseball 27"
    [[ -s "$real/data/stats/historical_database.odb" ]] || { echo "Steam의 게임 데이터가 없어요"; return 1; }
    mkdir -p "$ISO_R/game" "${ISO_STEAM%/*}" "$work/guard" && cp -Rc "$real" "$ISO_STEAM" && cp -c "$steam/appmanifest_4045750.acf" "$ISO_HOME/Library/Application Support/Steam/steamapps/" || return 1
    cp -Rc "$real/OOTP Baseball 27.app" "$real/data" "$ISO_R/game/" || return 1
    for here in "$ISO_R/game" "$ISO_STEAM"; do mkdir -p "$here/temp" "$here/data/live_start" || return 1; done
    mkdir -p "$ISO_HOME/Library/Caches/Out of the Park Developments/OOTP Baseball 27" || return 1
    box_rules "$work" > "$work/box.sb" || return 1
    python3 -I "$BOX_PY" check "$work" || return 1
    local probe; for probe in "$HOME/.ootp-box-$$" "$real/.ootp-box-$$" "$HOME/Library/Application Support/OOTP27 Editor/.ootp-box-$$" \
        "$ISO_R/game/.ootp-box-$$" "$ISO_R/game/data/.ootp-box-$$" "$ISO_STEAM/data/.ootp-box-$$" "$work/guard/.ootp-box-$$" "$work/box.sb"; do
        if box_run "$work" /usr/bin/touch "$probe" 2>/dev/null; then [[ "$probe" == *.ootp-box-$$ ]] && rm -f "$probe"; echo "샌드박스가 쓰기를 막지 못했어요"; return 1; fi
    done
    for temp in "$ISO_HOME/Library/Caches/Out of the Park Developments/OOTP Baseball 27" "$ISO_R/game/temp" "$ISO_STEAM/temp"; do
        box_run "$work" /bin/sh -c 'touch "$1/.probe" && rm "$1/.probe"' sh "$temp" || { echo "임시 폴더를 쓸 수 없어요"; return 1; }
    done
    box_run "$work" /usr/bin/touch "$work/box-ok"
}
# The last rule that matches counts. The folders above the closed ones cannot be renamed, or the rules would miss them.
box_rules() {
    local work="$1" part path app="Library/Application Support"
    printf '(version 1)\n(allow default)\n(deny file-write*)\n(allow file-write* (subpath "%s") (subpath "/dev")' "$work"
    for part in DARWIN_USER_TEMP_DIR DARWIN_USER_CACHE_DIR; do path=$(getconf $part) && path=$(cd "$path" && pwd -P) || return 1; printf ' (subpath "%s")' "$path"; done
    printf ')\n(deny file-write* (subpath "%s") (subpath "%s") (subpath "%s/guard") (literal "%s/box.sb"))\n' "$ISO_R/game" "$ISO_STEAM" "$work" "$work"
    printf '(allow file-write*'; for path in "$ISO_R/game" "$ISO_STEAM"; do printf ' (subpath "%s/temp") (subpath "%s/data/live_start")' "$path" "$path"; done
    printf ')\n(deny file-write-unlink (literal "%s")' "$work"
    for path in "" "/Library" "/Library/Caches" "/Library/Caches/Out of the Park Developments" "/Library/Caches/Out of the Park Developments/OOTP Baseball 27" "/$app" "/$app/OOTP27 Editor" "/$app/OOTP27 Editor/game/temp" \
        "/$app/Steam" "/$app/Steam/steamapps" "/$app/Steam/steamapps/common" "/$app/Steam/steamapps/common/Out of the Park Baseball 27/temp"; do printf ' (literal "%s/home%s")' "$work" "$path"; done
    printf ')\n'
}
# env takes the variables as arguments: the system's own programs drop DYLD_* they are started with.
box_exec() { local w; w=$(cd "$1" && pwd -P) || exit 1; python3 -I "$BOX_PY" check "$w" || exit 1; box_sandbox "$@"; }   # in the background: $! is the program itself
box_sandbox() { local w; w=$(cd "$1" && pwd -P) || exit 1; shift; exec /usr/bin/sandbox-exec -f "$w/box.sb" /usr/bin/env HOME="$w/home" CFFIXED_USER_HOME="$w/home" "$@"; }
box_run() { ( box_sandbox "$@" ); }   # for isolate itself, which has just checked
boxed() { ( box_exec "$@" ); }
