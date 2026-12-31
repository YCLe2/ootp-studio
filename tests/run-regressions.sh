#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
out=$(mktemp -d)
python3 tests/check-formats.py
flags=(-O2)
if [[ ${SANITIZE:-0} == 1 ]]; then
    flags=(-O1 -g -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=all)
fi
# Every test on its own, as many at a time as the Mac has fast cores; what each one says comes out whole, and one that fails fails them all.
jobs_max=$(sysctl -n hw.perflevel0.logicalcpu 2>/dev/null || sysctl -n hw.ncpu); names=(); pids=()
start() {   # <name> <command that builds $out/name>
    local name=$1; shift; while (( $(jobs -rp | wc -l) >= jobs_max )); do sleep 0.05; done
    { "$@" && { [[ $name == link ]] || "$out/$name"; }; } > "$out/$name.log" 2>&1 & names+=("$name"); pids+=($!)
}
for suite in live/event ratings learn play runs gloves decision strategy additions optimizer scenarios grades advstats list hub office fa winter rules focus options lineup membership spare steer scoutreport season clubbook; do
    case "$suite" in
        ratings|learn) set -- src/evaluation/ratings.c src/evaluation/projection.c src/evaluation/learn.c ;;
        play) set -- src/evaluation/play.c ;;
        steer) set -- src/evaluation/steer.c ;;
        optimizer) set -- -fblocks src/finance/dollars.c src/planning/contract_report.c src/planning/optimizer.c src/planning/plan_lineups.c src/planning/shortlist.c src/evaluation/lineup.c ;;
        scenarios) set -- -fblocks src/evaluation/scenarios.c src/evaluation/lineup.c ;;
        decision|live/event) set -- ;;
        strategy) set -- src/roster/strategy.c src/evaluation/{grades,runs}.c ;;
        runs) set -- src/evaluation/runs.c ;;
        gloves) set -- src/evaluation/{gloves,grades,runs}.c ;;
        additions) set -- src/evaluation/asking.c src/planning/additions.c src/planning/active.c src/planning/packages.c src/planning/package_search.c src/planning/overlap.c src/evaluation/lineup.c ;;
        grades) set -- src/evaluation/grades.c ;;
        advstats|membership|spare) set -- ;;
        office) set -- src/evaluation/{office,nine,orders,runs}.c src/roster/lineup.c ;;
        fa) set -- src/evaluation/{fa,office,runs}.c ;;
        lineup) set -- src/evaluation/lineup.c ;;
        winter) set -- src/evaluation/winter.c ;;
        rules) set -- src/evaluation/rules.c src/finance/dollars.c ;;
        focus) set -- src/development/focus.c ;;
        list) set -- src/evaluation/grades.c ;;
        season) set -- src/planning/season.c ;;
        clubbook) set -- src/evaluation/clubbook.c ;;
        scoutreport) set -- src/evaluation/scoutreport.c src/evaluation/grades.c ;;
        options) set -- src/finance/options.c ;;
        hub) set -- src/evaluation/runs.c src/evaluation/orders.c src/evaluation/farm.c src/evaluation/staff.c src/evaluation/awards.c src/evaluation/lab.c src/evaluation/injury.c src/evaluation/milestones.c src/rosterplan.c ;;
    esac
    start "${suite##*/}" clang "${flags[@]}" -ffunction-sections -fdata-sections "tests/$suite-regression.c" "$@" -Wl,-dead_strip -o "$out/${suite##*/}"
done
start outcomes clang "${flags[@]}" -fobjc-arc -framework Foundation tests/outcomes-regression.m src/evaluation/outcomes.m src/evaluation/acquisitions.m src/evaluation/route_replay.m src/evaluation/offer_history.m src/finance/dollars.c src/evaluation/recommendations.m src/evaluation/calibration.m src/evaluation/forecast.m -o "$out/outcomes"
start trade clang "${flags[@]}" -fobjc-arc -framework Foundation tests/trade-regression.m src/planning/trade_report.m src/planning/journal.m src/tradepolicy.c src/finance/dollars.c -o "$out/trade"
start rulebook clang "${flags[@]}" -fobjc-arc -framework Foundation tests/rulebook-regression.m src/evaluation/rules.c src/finance/dollars.c -o "$out/rulebook"
start theme clang "${flags[@]}" -fobjc-arc -Isrc -framework Cocoa tests/theme-regression.m src/ui/Theme.m -o "$out/theme"
clang "${flags[@]}" -c src/dice.c -o "$out/dice.o"; clang++ "${flags[@]}" -std=c++17 tests/dice-regression.cpp "$out/dice.o" -o "$out/dice"; "$out/dice"
link_test() {   # the link between the app and the game, both ends built
    mkdir -p "$out/gen" "$out/old"; python3 src/remote/generate.py tests/link-seam.txt "$out/gen"
    { cat tests/link-seam.txt; echo '# a later version'; } > "$out/old.txt"; python3 src/remote/generate.py "$out/old.txt" "$out/old"
    link=("${flags[@]}" -Isrc -fobjc-arc -framework Foundation src/remote/wire.c)
    clang "${link[@]}" tests/link-game.m src/remote/server.m "$out/gen/seam_server.m" -o "$out/link-game"
    clang "${link[@]}" tests/link-game.m src/remote/server.m "$out/old/seam_server.m" -o "$out/link-old"
    clang "${link[@]}" tests/link-regression.m src/remote/client.m "$out/gen/seam_client.m" -o "$out/link"
    "$out/link" "$out/link-game" "$out/link-old" "$(mktemp -d)/s"
}
start link link_test
failed=0; for i in "${!pids[@]}"; do wait "${pids[$i]}" || { failed=1; echo "FAIL ${names[$i]}"; }; cat "$out/${names[$i]}.log"; done
(( failed == 0 )) || exit 1
