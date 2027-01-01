#!/bin/bash
# Builds the app, and tests its state and windows against a pretend game.
# Usage: tests/studio/ui/check.sh [folder for pictures of the windows]
set -euo pipefail
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'wait; rm -rf "$tmp"' EXIT
tools/build-studio-app.sh "$tmp" >/dev/null & # at the same time as the test's own build
app=$!
. tools/studio-app-sources.sh
for file in "${studio_c[@]}" tests/studio/ui/game.c; do
    clang -std=c11 -Wall -Wextra -Werror -pedantic -mmacosx-version-min=14.0 -Isrc -Itests/studio/ui \
        -c "$file" -o "$tmp/$(basename "$file").o"
done
swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" \
    -Xcc -Isrc -import-objc-header tests/studio/ui/game.h \
    "${studio_swift[@]}" tests/studio/ui/main.swift "$tmp"/*.o -o "$tmp/ui"
wait $app
cmp src/studio/editor/catalog/fields.csv "$tmp/OOTP Studio.app/Contents/Resources/fields.csv"
# Both sides of an ability as the model calculates them: what is stored, changed and made of it.
python3 -I - > "$tmp/splits" <<'P'
import contextlib, io, runpy
with contextlib.redirect_stdout(io.StringIO()):
    model = runpy.run_path("tests/studio/editor/splits.py")
made, preview, here, refused = (model[name] for name in ("made", "preview", "HERE", "Refused"))
for step in range(20, 73, 2):
    for total in range(20, 600, 29):
        try:
            now = made(total, step / 40)
        except refused:
            continue
        for what, asks in (("overall", (0, 1, 2, 150, 299, 300, 301, 427, 560, 599, 600, 601, now.overall, total)),
                           ("left", (0, 1, 149, 333, 600, 601, now.left)), ("right", (1, 151, 450, 600, now.right)),
                           ("ratio", (0.0, 1e-300, 0.3, 0.8, 1.0, 1.333, 5.0, 1e9, now.ratio))):
            for asked in asks:
                try:
                    shown = preview(now, what, asked, **here)
                    new = shown.after
                    result = f"{new.overall} {new.left} {new.right} {new.ratio!r} {shown.rounding}"
                except refused as error:
                    result = str(error)
                print(now.overall, now.left, now.right, repr(now.ratio), what, asked, result, sep="|")
P
export OOTP_TEST_SPLITS=$tmp/splits
# The Assistant has no way to a player's hidden values.
if grep -rnE 'studio_ui_field|FieldReader|FieldModel|client_fields|READONLY_FIELDS' \
    src/studio/assistant src/studio/ui/compare; then
    echo "studio ui: the Assistant uses the Editor's fields" >&2
    exit 1
fi
# Only the mock editor converts with a league: nothing reads or shows one of a real save.
if grep -rnE 'League(Scale|Reading|Strip)|MockLeague|studio_league|STUDIO_SCALE_|connection/league' src/studio |
    grep -vE '^src/studio/(shared/connection/league\.[ch]|ui/bridge\.[ch]|ui/edit/(LeagueScale|LeagueStrip|MockLeague|EditModel|EditScreen)\.swift):'; then
    echo "studio ui: a league is used outside the mock editor" >&2
    exit 1
fi
# The same conversion as the model that was compared with the game.
python3 -I - > "$tmp/league" <<'P'
import runpy
model = runpy.run_path("tests/studio/live/scale.py")
scaled, grounded, shown, unusable = (model[name] for name in ("scaled", "grounded", "shown_ability", "Unusable"))
def tried(make, *given):
    try:
        return make(*given)
    except unusable:
        return "x"
for average, spread in ((410, 37.42582407499276), (390, 50.0), (400, 49.5), (353, 23.4), (161, 35.0), (1, 0.5), (600, 600.0), (499, 71.3),
                        (1, 5e-324), (5, 1e-310), (9, 1e-300), (5, 0.0), (5, -1.0), (400, 5e-324), (0x7fff, 1.0),
                        (400, float("inf")), (400, float("nan")), (9, float("-inf"))):
    for raw in (*range(0, 651), -0x8000, -1, 0x7fff):
        value = tried(scaled, raw, average, spread)
        if value == "x":
            print(average, repr(spread), raw, "x", sep="|")
            continue
        balls = (0, 1, 26, 27, 54, 55, 80, 81, 99)[raw % 9]
        ground = tried(grounded, value, balls)
        print(average, repr(spread), raw, value, shown(value), balls, ground, shown(ground), sep="|")
P
export OOTP_TEST_LEAGUE=$tmp/league
OOTP_TEST_SHOWN=$(python3 -I -c '
import runpy
fields = runpy.run_path("tests/studio/live/fields.py")
print(*[fields["shown_general"](raw) for raw in range(651)], sep=",")')
export OOTP_TEST_SHOWN
"$tmp/ui" "$@"
