#!/bin/bash
# Builds the read-only host library. It installs and starts nothing.
# Usage: tools/build-studio-host.sh [output] [arch]   (the game is x86_64)
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-build/studio/ootp-studio-host.dylib}
arch=${2:-x86_64}
mkdir -p "$(dirname "$out")"
connection=src/studio/shared/connection
clang -arch "$arch" -mmacosx-version-min=11.0 -std=c11 -O2 -Wall -Wextra -Werror \
    -pedantic -fvisibility=hidden -Isrc -dynamiclib -install_name @rpath/ootp-studio-host.dylib \
    "$connection"/{readonly,team_context,game_host,listener,attach}.c -o "$out"
codesign --force --sign - "$out" 2>/dev/null
echo "built $out"
