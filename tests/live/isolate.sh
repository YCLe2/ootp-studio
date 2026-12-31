# Sourced by every script that starts a game. A test game erased the installed game copy and, through the copy's data
# link, Steam's whole data folder (2026-12-28), so a test never gets a path to the real ones:
#   isolate <work>              clones the game with its data into <work>/home (APFS clones) and writes the sandbox rules
#   boxed <work> <command ...>  runs a command that can write in <work> and nowhere else that matters
# isolate fails, and no game may start, unless a write outside is really refused.
isolate() {
    local work steam real; work=$(cd "$1" && pwd -P); steam="$HOME/Library/Application Support/Steam/steamapps"; real="$steam/common/Out of the Park Baseball 27"
    ISO_HOME="$work/home"; ISO_R="$ISO_HOME/Library/Application Support/OOTP27 Editor"; ISO_STEAM="$ISO_HOME/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27"
    ISO_GAME="$ISO_R/game/OOTP Baseball 27.app/Contents/MacOS/OOTP Baseball 27"
    [[ -s "$real/data/stats/historical_database.odb" ]] || { echo "Steam의 게임 데이터가 없어요"; return 1; }
    mkdir -p "$ISO_R/game" "${ISO_STEAM%/*}" && cp -Rc "$real" "$ISO_STEAM" && cp -c "$steam/appmanifest_4045750.acf" "$ISO_HOME/Library/Application Support/Steam/steamapps/" || return 1
    cp -Rc "$real/OOTP Baseball 27.app" "$ISO_R/game/" && ln -s "$ISO_STEAM/data" "$ISO_R/game/data" || return 1
    if find "$ISO_HOME" -type l -print0 | xargs -0 -n1 readlink | grep '^/' | grep -vF "$work/"; then echo "복사본에 바깥을 가리키는 링크가 있어요"; return 1; fi
    printf '(version 1)\n(allow default)\n(deny file-write*)\n(allow file-write* (subpath "%s") (subpath "/dev") (subpath "/private/var/folders"))\n' "$work" > "$work/box.sb"
    local probe; for probe in "$HOME/.ootp-box-$$" "$real/.ootp-box-$$" "$HOME/Library/Application Support/OOTP27 Editor/.ootp-box-$$"; do
        if boxed "$work" /usr/bin/touch "$probe" 2>/dev/null || [[ -e "$probe" ]]; then rm -f "$probe"; echo "샌드박스가 쓰기를 막지 못했어요"; return 1; fi
    done
    boxed "$work" /usr/bin/touch "$work/box-ok"
}
# env takes the variables as arguments: the system's own programs drop DYLD_* they are started with.
box_exec() { local w; w=$(cd "$1" && pwd -P); shift; exec /usr/bin/sandbox-exec -f "$w/box.sb" /usr/bin/env HOME="$w/home" CFFIXED_USER_HOME="$w/home" "$@"; }   # in the background: $! is the program itself
boxed() { ( box_exec "$@" ); }
