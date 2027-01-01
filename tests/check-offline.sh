#!/bin/bash
# No Steam, game, installer or save access. The optional full pass rebuilds
# the editor locally and loads it in a standalone test process.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--full) ;;
    *) echo "usage: bash tests/check-offline.sh [--full]" >&2; exit 2 ;;
esac
# Together with the rest; its output comes first below.
bash tests/studio/assistant/lineup/check.sh
ui_out=$(mktemp)
tests/studio/ui/check.sh > "$ui_out" 2>&1 &
ui=$!
trap 'kill "$ui" 2>/dev/null || true; rm -f "$ui_out"' EXIT
(
    studio_tmp=$(mktemp -d)
    trap 'rm -f "$studio_tmp/eligibility" "$studio_tmp/readonly" "$studio_tmp/league" "$studio_tmp/team_context" "$studio_tmp/game_host" "$studio_tmp/game_host_threads" "$studio_tmp/team_view" "$studio_tmp/stats_view" "$studio_tmp/compare"; rmdir "$studio_tmp"' EXIT
    clang -std=c11 -Wall -Wextra -Werror -pedantic -Isrc tests/studio/integration/eligibility.c -o "$studio_tmp/eligibility"
    "$studio_tmp/eligibility"
    clang -std=c11 -Wall -Wextra -Werror -pedantic -Isrc src/studio/shared/connection/readonly.c tests/studio/integration/readonly.c -o "$studio_tmp/readonly"
    "$studio_tmp/readonly"
    clang -std=c11 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc src/studio/shared/connection/readonly.c src/studio/shared/connection/league.c tests/studio/integration/league.c -o "$studio_tmp/league"
    "$studio_tmp/league"
    clang -std=c11 -Wall -Wextra -Werror -pedantic -Isrc src/studio/shared/connection/readonly.c src/studio/shared/connection/team_context.c tests/studio/integration/team_context.c -o "$studio_tmp/team_context"
    "$studio_tmp/team_context"
    clang -std=c11 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc src/studio/shared/connection/readonly.c src/studio/shared/connection/team_context.c src/studio/shared/connection/game_host.c tests/studio/integration/game_host.c -o "$studio_tmp/game_host"
    "$studio_tmp/game_host"
    clang -std=c11 -Wall -Wextra -Werror -pedantic -fsanitize=thread -Isrc src/studio/shared/connection/readonly.c src/studio/shared/connection/team_context.c src/studio/shared/connection/game_host.c tests/studio/integration/game_host.c -o "$studio_tmp/game_host_threads"
    TSAN_OPTIONS=halt_on_error=1 "$studio_tmp/game_host_threads"
    clang -std=c11 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc src/studio/shared/snapshot/team_view.c tests/studio/integration/team_view.c -framework CoreFoundation -o "$studio_tmp/team_view"
    "$studio_tmp/team_view"
    clang -std=c11 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc src/studio/shared/snapshot/team_view.c src/studio/shared/snapshot/stats_view.c tests/studio/integration/stats_view.c -framework CoreFoundation -o "$studio_tmp/stats_view"
    "$studio_tmp/stats_view"
    clang -std=c11 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc src/studio/shared/snapshot/stats_view.c src/studio/assistant/players/compare.c src/evaluation/grades.c tests/studio/assistant/compare.c -o "$studio_tmp/compare"
    "$studio_tmp/compare"
)
wait "$ui" || { cat "$ui_out" >&2; exit 1; }
cat "$ui_out"
python3 -I tests/studio/editor/catalog.py
python3 -I tests/studio/editor/compare.py
python3 -I tests/studio/editor/read.py
python3 -I tests/studio/editor/change.py
python3 -I tests/studio/editor/splits.py
python3 -I tests/studio/editor/backup.py
python3 -I tests/studio/live/temp_folder.py
python3 -I tests/studio/live/game_state.py
python3 -I tests/studio/live/progress.py --test
python3 -I tests/studio/live/scale.py --test
tests/live/check-box.sh
tests/studio/integration/attach.sh
tests/run-regressions.sh
python3 tests/live/check-events.py
python3 tests/check-season.py tests/fixtures/qa/mlb-2032-2033.txt
git apply --check tests/legacy/season/season.patch
if [[ ${1:-} == --full ]]; then
    SANITIZE=1 tests/run-regressions.sh
    ./build.sh
    tests/check-build.sh
fi
python3 tests/check-season.py --seasons 6 tests/fixtures/qa/mlb-2032-2037.txt --records tests/fixtures/mlb-2037-history.json
python3 tests/check-season.py --seasons 1 tests/fixtures/qa/mlb-finance-one.txt --records tests/fixtures/mlb-finance-one.json
