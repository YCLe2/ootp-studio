#!/bin/bash
# Compare the same three teams against a fixed reference league.
set -euo pipefail
csv=$1
dest=$2
shift 2
mkdir -p "$dest"
csv=$(cd "$csv" && pwd)
dest=$(cd "$dest" && pwd)
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
cp -R src "$tmp/"
patchfile="$PWD/tests/offline/bid-before.patch"
(cd "$tmp" && git apply "$patchfile")
for v in before after; do
    root=$PWD
    if [[ $v == before ]]; then root=$tmp; fi
    clang -O2 -fblocks -I"$root/src" -dynamiclib tests/offline/season.c \
        "$root"/src/planning/{optimizer,plan_lineups,shortlist}.c \
        "$root/src/evaluation/lineup.c" "$root/src/tradepolicy.c" -o "$tmp/$v.dylib"
done
if [[ $# == 0 ]]; then set -- 0 101 302 703; fi
for seed in "$@"; do
    for v in before after; do
        python3 tests/offline/season.py "$tmp/$v.dylib" "$csv" "$dest/$v-$seed.json" \
            --competitive --rockies --control-year --seed-offset "$seed" --opponents "$tmp/before.dylib"
    done
done
