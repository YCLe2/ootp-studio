#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
clang -O2 -fblocks -Isrc -dynamiclib tests/offline/season.c src/planning/{optimizer,plan_lineups,shortlist}.c src/evaluation/lineup.c src/tradepolicy.c -o "$out/season.dylib"
python3 tests/offline/season.py "$out/season.dylib" "$@"
