#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -warnings-as-errors src/studio/ui/lineup/{BattingOrder,Lineup,SampleLineup}.swift \
    tests/studio/assistant/lineup/main.swift -o "$tmp/lineup"
"$tmp/lineup"
