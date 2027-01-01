#!/bin/bash
# Runs the game with the read-only host, a tool that opens saves (load.c) and one that
# copies player records out (fields.c), in a clone that cannot reach the real one.
#   isolated.sh setup <work>   clones the game (tests/live/isolate.sh) and builds the host
#   isolated.sh start <work>   starts the clone in the background and prints its PID;
#                              OOTP_TEST_PROGRESS=1 adds the recorder progress.c
#   isolated.sh finish <work> [save.lg ...]
#                              after the game has ended: how it ended, whether the game's files changed
#                              and whether each save is as it was. Name the saves the test saved on purpose.
#                              The game saves without asking when it quits or goes to its start screen, and
#                              a run of days writes auto-save even if it stops before the first day is over.
#                              No new start before. What fails here once is never started again.
# Exporting the CSV files and opening a player's page write to the player records (game-actions.txt):
# copy the records before either, and never call a save unchanged after one.
# Stop it with "kill <PID>" when no save is being written, or with the game's own Quit. That
# empties its temp folder, which in an old clone was the game's folder; in this one it is the
# clone's cache folder, as tried with the real game (plan/02-pipeline/isolation.txt).
# Advancing days can earn achievements, and the game sends those to the Steam account that
# is signed in on this Mac. Ask before a test that plays days.
# On top of isolate.sh the internet is refused. Only this Mac's own addresses and
# sockets inside <work> stay open, because the game does not start unless the Steam
# client answers. Steam itself is outside the box, so compare its userdata folder
# before and after a test. The user's saves are never copied; make test saves inside
# the clone. Keep <work> short: a socket path has at most 103 bytes.
set -euo pipefail
command=${1:?setup, start or finish}
work=$(cd "${2:?work folder}" && pwd -P)
cd "$(dirname "$0")/../../.."
. tests/live/isolate.sh
socket=$work/s
user="Application Support/Out of the Park Developments/OOTP Baseball 27"

case $command in
setup)
    [[ -z $(ls -A "$work") ]] || { echo "the work folder is not empty" >&2; exit 1; }
    ((${#socket} <= 103)) || { echo "the work folder's path is too long" >&2; exit 1; }
    isolate "$work"
    printf '(deny network*)\n(allow network* (local unix-socket (subpath "%s")) (remote unix-socket (subpath "%s")))\n(allow network-outbound (remote ip "localhost:*"))\n(allow network-bind network-inbound (local ip "localhost:*"))\n' \
        "$work" "$work" >> "$work/box.sb"
    /usr/bin/nc -z -G 3 1.1.1.1 443 2>/dev/null || { echo "no internet to test the block with" >&2; exit 1; }
    if boxed "$work" /usr/bin/nc -z -G 3 1.1.1.1 443 2>/dev/null; then
        echo "the sandbox did not refuse the internet" >&2; exit 1
    fi
    mkdir -p "$work/home/$user/saved_games"
    cp -R "$HOME/$user/config" "$work/home/$user/"
    tools/build-studio-host.sh "$work/host.dylib"
    clang -arch x86_64 -std=c11 -Wall -Wextra -Werror -pedantic -DLOAD_ADDRESS=0x100b609de \
        -dynamiclib tests/studio/live/load.c -o "$work/load.dylib"
    clang -arch x86_64 -std=c11 -Wall -Wextra -Werror -pedantic \
        -dynamiclib tests/studio/live/fields.c -o "$work/fields.dylib"
    clang -arch x86_64 -std=c11 -Wall -Wextra -Werror -pedantic \
        -dynamiclib tests/studio/live/progress.c -o "$work/progress.dylib"
    echo "$work/host.dylib:$work/load.dylib:$work/fields.dylib" > "$work/ready" # what start puts into the game
    ;;
start)
    [[ -f $work/ready ]] || { echo "run setup first" >&2; exit 1; }
    [[ ! -e $work/guard/started ]] || { echo "the last game was not finished: isolated.sh finish $work" >&2; exit 1; }
    python3 -I tests/live/box.py check "$work"
    python3 -I tests/live/box.py saves "$work"
    python3 -I tests/live/box.py record "$work" "$HOME/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27"
    rm -f "$work/guard/ended"; touch "$work/guard/started"
    ISO_HOME=$work/home; libraries=$(cat "$work/ready")
    libraries=$libraries${OOTP_TEST_PROGRESS:+:$work/progress.dylib}
    cd "$ISO_HOME/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27"
    (
    box_exec "$work" SteamAppId=4045750 SteamGameId=4045750 OOTP_STUDIO_SOCKET="$socket" \
        OOTP_TEST_LOAD="$work/load" \
        ${libraries:+DYLD_INSERT_LIBRARIES="$libraries"} \
        "$ISO_HOME/Library/Application Support/OOTP27 Editor/game/OOTP Baseball 27.app/Contents/MacOS/OOTP Baseball 27" \
        >> "$work/game.log" 2>&1 < /dev/null &
    game=$!; echo $game > "$work/guard/started"
    code=0; wait $game || code=$?
    echo $code > "$work/guard/ended"
    ) > /dev/null 2>&1 &
    until [[ -s $work/guard/started ]]; do sleep 0.05; done
    cat "$work/guard/started"
    ;;
finish)
    [[ -s $work/guard/started ]] || { echo "no game was started" >&2; exit 1; }
    if kill -0 "$(cat "$work/guard/started")" 2>/dev/null; then echo "the game is still running" >&2; exit 1; fi
    [[ ! -e $work/guard/rejected ]] || { echo "this clone was rejected before" >&2; exit 1; }
    bad=0
    case $(cat "$work/guard/ended" 2>/dev/null) in
        0) echo "ended by itself" ;;
        143) echo "stopped with kill" ;;
        "") echo "it is not known how the game ended"; bad=1 ;;
        *) echo "ended abnormally: $(cat "$work/guard/ended")"; bad=1 ;;
    esac
    python3 -I tests/live/box.py compare "$work" "${@:3}" || bad=1
    ((bad == 0)) || { python3 -I tests/live/box.py reject "$work"; echo "do not use this clone again" >&2; exit 1; }
    rm "$work/guard/started" "$work/guard/ended"
    echo "nothing else changed"
    ;;
*)
    echo "unknown command $command" >&2; exit 2
    ;;
esac
