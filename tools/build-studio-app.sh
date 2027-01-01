#!/bin/bash
# Builds "OOTP Studio.app", the new app. It installs and starts nothing.
# Usage: tools/build-studio-app.sh [output folder]
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-build/studio}
app="$out/OOTP Studio.app/Contents"
target=$(uname -m)-apple-macosx14.0
objects=$(mktemp -d)
trap 'rm -rf "$objects"' EXIT
mkdir -p "$app/MacOS" "$app/Resources"
cp src/studio/editor/catalog/fields.csv "$app/Resources/"
. tools/studio-app-sources.sh
for file in "${studio_c[@]}"; do
    clang -target "$target" -std=c11 -O2 -Wall -Wextra -Werror -Isrc -c "$file" \
        -o "$objects/$(basename "$file").o"
done
swiftc -swift-version 5 -warnings-as-errors -O -whole-module-optimization -target "$target" \
    -module-name OOTPStudio -Xcc -Isrc -import-objc-header src/studio/ui/bridge.h \
    "${studio_swift[@]}" src/studio/ui/StudioApp.swift "$objects"/*.o -o "$app/MacOS/OOTP Studio"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>io.github.ycle2.ootp-studio</string>
    <key>CFBundleName</key><string>OOTP Studio</string>
    <key>CFBundleExecutable</key><string>OOTP Studio</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleDevelopmentRegion</key><string>ko</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$out/OOTP Studio.app" 2>/dev/null
echo "built $out/OOTP Studio.app"
