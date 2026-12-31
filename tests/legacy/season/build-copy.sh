#!/bin/bash
# Only build in a new temporary directory. Never run the installer from this copy.
set -euo pipefail
cd "$(dirname "$0")/../../.."
work=$(mktemp -d /private/tmp/ootp-season.XXXXXXXX)
cp -R src install build.sh "$work/"
cp tests/live/event.h "$work/src/"
patch -s -d "$work" -p1 < tests/legacy/season/season.patch
(cd "$work" && ./build.sh)
printf 'Test build only %s\n' "$work"
