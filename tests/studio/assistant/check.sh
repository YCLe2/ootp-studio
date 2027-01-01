#!/bin/bash
# The Assistant's own tests; run by tests/check-offline.sh. No game and no save.
set -euo pipefail
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
clang -std=c11 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc src/studio/shared/snapshot/stats_view.c src/studio/assistant/players/compare.c src/evaluation/grades.c tests/studio/assistant/compare.c -o "$tmp/compare"
"$tmp/compare"
