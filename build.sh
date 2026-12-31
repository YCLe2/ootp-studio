#!/bin/zsh
# Build the editor: the engine that goes into the game (a dylib; x86_64, the game runs under Rosetta) and the app with its window.
set -euo pipefail
cd "${0:A:h}"
mkdir -p build/gen
python3 src/remote/generate.py src/remote/seam.txt build/gen   # both ends of the link between the app and the game
# Each file on its own, as many at a time as the Mac has fast cores; leaves the objects in $out, in the order of the files.
FLAGS=(-O2 -mmacosx-version-min=11.0 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -Wno-unused-command-line-argument -Isrc)
JOBS=$(sysctl -n hw.perflevel0.logicalcpu 2>/dev/null || sysctl -n hw.ncpu)
compile() {   # <folder for the objects> "<arch flags>" <files>
  local dir=$1 arch=$2 f; shift 2; rm -rf "$dir"; mkdir -p "$dir"; out=()
  for f in "$@"; do out+="$dir/${f//\//_}.o"; done
  for f in "$@"; do print -rN -- "$f" "$dir/${f//\//_}.o"; done | xargs -0 -n 2 -P "$JOBS" sh -c 'f=$0; o=$1; exec clang '"${FLAGS[*]} $arch"' -c "$f" -o "$o"'
}
compile build/obj/engine "-arch x86_64" \
  src/core.c src/dice.c src/core/snapshot.c src/game.c src/features.c src/growth.c src/contract.c src/unlock.c src/atbat.c src/ime.m \
  src/finance/contracts.c src/finance/terms.c src/finance/options.c src/evaluation/projection.c src/evaluation/learn.c src/evaluation/learner.m src/evaluation/play.c src/evaluation/playlog.c src/evaluation/steer.c src/evaluation/steerlog.c src/evaluation/clubbook.c src/clublog.c src/evaluation/ratings.c src/evaluation/grades.c src/profile.c src/club.c src/hub.c src/hub_plan.c src/season.c src/signings.c src/planning/season.c src/league_now.c src/votes.c src/evaluation/runs.c src/evaluation/gloves.c src/evaluation/orders.c src/evaluation/nine.c src/evaluation/farm.c src/evaluation/staff.c src/evaluation/awards.c src/evaluation/lab.c src/evaluation/injury.c src/evaluation/milestones.c src/evaluation/office.c src/evaluation/fa.c src/evaluation/winter.c src/evaluation/rules.c src/finance/dollars.c src/rules.m src/office.c src/fa.c src/evaluation/asking.c src/asks.c src/photo.c src/evaluation/league.c src/planning/international.c src/planning/additions.c src/planning/active.c src/planning/packages.c src/planning/package_search.c src/planning/overlap.c src/planning/optimizer.c src/planning/plan_lineups.c src/planning/shortlist.c src/planning/journal.m src/planning/trade_report.m src/planning/contract_report.c src/development/fit.c src/roster/lineup.c src/roster/strategy.c src/evaluation/scenarios.c src/evaluation/lineup.c src/store.m src/roles.m src/tradepolicy.c src/trade.m src/stove.m src/draft.m src/ilauto.c src/day.c src/focus.c src/development/focus.c src/evaluation/outcomes.m src/evaluation/acquisitions.m src/evaluation/route_replay.m src/evaluation/offer_history.m src/evaluation/recommendations.m src/evaluation/calibration.m src/evaluation/forecast.m src/record.m src/tabutil.c src/rosterplan.c src/roster.c src/words.c src/lookup.c src/panel.m src/remote/wire.c src/remote/bridge.m src/remote/server.m build/gen/seam_server.m src/main.m
clang -arch x86_64 -mmacosx-version-min=11.0 -dynamiclib -fobjc-arc -framework Foundation -framework Cocoa \
  -install_name @rpath/ootp27-editor.dylib -Wl,-dead_strip $out -o build/ootp27-editor.dylib
codesign --force --sign - build/ootp27-editor.dylib
echo "built build/ootp27-editor.dylib"

# Updater helper app (native); the LaunchAgent runs it after Steam changes the game files.
# Rebuilt only when its source changes: a new build has a new signature, and macOS then asks
# for its App Management permission again.
UPD="build/OOTP27 Editor Updater.app/Contents/MacOS/OOTP27 Editor Updater"
if [[ ! -x "$UPD" || install/updater.c -nt "$UPD" ]]; then
  APPDIR="build/OOTP27 Editor Updater.app/Contents"
  rm -rf "build/OOTP27 Editor Updater.app"; mkdir -p "$APPDIR/MacOS"
  clang -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -Wall install/updater.c -o "$UPD"
  cat > "$APPDIR/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.ootp27editor.updater</string>
  <key>CFBundleName</key><string>OOTP27 Editor Updater</string>
  <key>CFBundleExecutable</key><string>OOTP27 Editor Updater</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSBackgroundOnly</key><true/>
</dict></plist>
PL
  codesign --force --sign - --identifier com.ootp27editor.updater "build/OOTP27 Editor Updater.app"
  echo "built updater (allow it again under App Management)"
fi

# "OOTP Studio.app": the editor's window, and the button that starts the game. What only calculates is linked in; the rest is asked of the game.
MAIN="build/OOTP Studio.app/Contents"
rm -rf "build/OOTP Studio.app" build/icon.iconset; mkdir -p "$MAIN/MacOS" "$MAIN/Resources" build/icon.iconset
compile build/obj/app "-arch arm64 -arch x86_64" \
  src/app/App.m src/ui.m src/ui/*.m src/remote/wire.c src/remote/client.m build/gen/seam_client.m \
  src/words.c src/tabutil.c src/hub_plan.c src/roster/lineup.c src/evaluation/{grades,scoutreport,runs,orders,nine,farm,awards,lab,lineup,milestones,office,fa,rules}.c src/rosterplan.c src/finance/dollars.c src/planning/{additions,active,packages,package_search,overlap}.c
clang -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -fobjc-arc -framework Cocoa -Wl,-dead_strip $out -o "$MAIN/MacOS/OOTP Studio"
clang -O2 -fobjc-arc -framework Cocoa install/icon.m -o build/icon && build/icon build/icon.iconset && iconutil -c icns build/icon.iconset -o "$MAIN/Resources/icon.icns"
rm -rf build/icon.iconset build/icon
cat > "$MAIN/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.ootp27editor.app</string>
  <key>CFBundleName</key><string>OOTP Studio</string>
  <key>CFBundleExecutable</key><string>OOTP Studio</string>
  <key>CFBundleIconFile</key><string>icon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>3.0.0</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PL
codesign --force --sign - "build/OOTP Studio.app"
echo "built OOTP Studio.app"
