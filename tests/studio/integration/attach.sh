#!/bin/bash
# Loads the host library into a stand-in program and asks it over the socket.
# No game: the stand-in is another build, so every request must be refused.
set -euo pipefail
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d /tmp/ootp-studio.XXXXXX)
pid=
cleanup() {
    [[ -z $pid ]] || { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; }
    rm -rf "$tmp"
}
trap cleanup EXIT
flags=(-std=c11 -Wall -Wextra -Werror -pedantic -Isrc)
connection=src/studio/shared/connection

tools/build-studio-host.sh "$tmp/host.dylib" "$(uname -m)" >/dev/null
clang "${flags[@]}" tests/studio/integration/attach.c -o "$tmp/program"
clang "${flags[@]}" "$connection"/{readonly,client}.c tests/studio/live/client.c -o "$tmp/client"
# Only compiled here, so the tools for a real game keep building.
clang "${flags[@]}" "$connection/readonly.c" tests/studio/live/stale.c -o "$tmp/stale"
clang "${flags[@]}" "$connection/readonly.c" tests/studio/live/stats.c -o "$tmp/stats"
clang "${flags[@]}" "$connection/readonly.c" src/studio/shared/snapshot/team_view.c \
    tests/studio/live/view.c -framework CoreFoundation -o "$tmp/view"
clang "${flags[@]}" -DLOAD_ADDRESS=0 -dynamiclib tests/studio/live/load.c -o "$tmp/load.dylib"
clang "${flags[@]}" "$connection/readonly.c" "$connection/listener.c" \
    tests/studio/integration/listener.c -o "$tmp/listener"
"$tmp/listener" "$tmp"
clang "${flags[@]}" "$connection"/{readonly,listener,client}.c \
    tests/studio/integration/client.c -o "$tmp/client_limits"
"$tmp/client_limits" "$tmp"

fail() { echo "attach: $1" >&2; exit 1; }
start() {
    DYLD_INSERT_LIBRARIES="$tmp/host.dylib" OOTP_STUDIO_SOCKET="$1" "$tmp/program" ${2:+"$2"} > "$tmp/out" &
    pid=$!
}
stop() { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=; }

for run in first again; do # the second run replaces the socket left behind
    start "$tmp/socket"
    for _ in $(seq 100); do
        code=0; out=$("$tmp/client" "$tmp/socket") || code=$?
        [[ $code == 2 ]] || break
        sleep 0.05
    done
    [[ $code == 1 && $out == "status code 8" ]] || fail "$run: exit $code, $out"
    [[ $(stat -f %Lp "$tmp/socket") == 600 ]] || fail "socket mode"
    kill -0 "$pid" 2>/dev/null || fail "$run: the program ended"
    stop
done

rm "$tmp/socket" # a busy main thread neither delays an answer nor is delayed
start "$tmp/socket" busy
for _ in $(seq 100); do [[ -S $tmp/socket && -s $tmp/out ]] && break; sleep 0.05; done
code=0; out=$("$tmp/client" "$tmp/socket") || code=$?
[[ $code == 1 && $out == "status code 8" ]] || fail "busy: exit $code, $out"
[[ $(cat "$tmp/out") == busy ]] || fail "the main thread was not busy"
stop

echo keep > "$tmp/file" # a file that is not a socket stays
start "$tmp/file"
sleep 0.3
kill -0 "$pid" 2>/dev/null || fail "the program ended without a socket"
[[ $(cat "$tmp/file") == keep ]] || fail "a file was replaced"
stop
echo "studio attach: ok"
