#!/bin/bash
# Opens a copy of the app as the Finder does, puts a new file in its place, and expects a new process with a window; no game, no real data.
set -euo pipefail
cd "$(dirname "$0")/.."; T=$(mktemp -d /private/tmp/ootp-relaunch.XXXXXX); app="$T/OOTP Studio.app"; ditto "build/OOTP Studio.app" "$app"
pid() { pgrep -nf "$T/OOTP 27" || true; }
trap 'p=$(pid); [[ -z $p ]] || kill $p; rm -rf "$T"' EXIT
OOTP_EDITOR_DATA="$T" open -n "$app"; sleep 4; a=$(pid); [[ -n $a ]] || { echo "FAIL the app did not start"; exit 1; }
ditto "build/OOTP Studio.app" "$T/new.app"; mv "$app" "$T/old.app"; mv "$T/new.app" "$app"
sleep 7; b=$(pid); [[ -n $b && $b != "$a" ]] || { echo "FAIL still the old process"; exit 1; }
kill -0 "$a" 2>/dev/null && { echo "FAIL two editors"; exit 1; }
cat > "$T/w.m" <<'M'
#import <Cocoa/Cocoa.h>
int main(int c, char **v) { for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, 0))) if ([w[@"kCGWindowOwnerPID"] intValue] == atoi(v[1]) && [w[@"kCGWindowBounds"][@"Width"] intValue] > 300) return 0; return 1; }
M
clang -framework Cocoa "$T/w.m" -o "$T/w"; "$T/w" "$b" || { echo "FAIL no window on screen"; exit 1; }
echo "PASS opened by itself, started again after its file was replaced, window on screen"
