#!/bin/bash
# Builds build/Almanac.app. Set SIGN_IDENTITY to choose a certificate ("-" for ad hoc).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Almanac
bin="$(swift build -c release --show-bin-path)/Almanac"
app=build/Almanac.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# SwiftPM records the minimum macOS version as the SDK version. macOS goes by that
# number when choosing a window style, so without the real one the app gets the
# old square-cornered, flat-toolbar look.
minos="$(plutil -extract LSMinimumSystemVersion raw Support/Info.plist)"
vtool -set-build-version macos "$minos" "$(xcrun --show-sdk-version)" -replace \
    -output "$app/Contents/MacOS/Almanac" "$bin"
chmod +x "$app/Contents/MacOS/Almanac"
cp Support/Info.plist "$app/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
    swift scripts/make-icon.swift build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$app/Contents/Resources/"

# The Dock plug-in must be a loadable bundle, which SwiftPM can't produce.
plugin="$app/Contents/PlugIns/AlmanacDockTile.plugin"
target="$(uname -m)-apple-macos15.0"
sdk="$(xcrun --show-sdk-path)"
mkdir -p "$plugin/Contents/MacOS"
cp DockPlugin/Info.plist "$plugin/Contents/Info.plist"
xcrun swiftc -O -wmo -parse-as-library -swift-version 5 -module-name AlmanacDockTile -target "$target" \
    -c Sources/DockIcon/DockIcon.swift DockPlugin/AlmanacDockTile.swift -o build/AlmanacDockTile.o
xcrun clang -bundle -target "$target" -isysroot "$sdk" -L"$sdk/usr/lib/swift" \
    build/AlmanacDockTile.o -o "$plugin/Contents/MacOS/AlmanacDockTile"

# With a real certificate macOS remembers calendar and location permission
# across rebuilds; ad hoc builds are asked again each time.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/[0-9]+\)/ {print $2; exit}')}"
codesign --force --options runtime --sign "${identity:--}" "$plugin"
codesign --force --options runtime --entitlements Support/Almanac.entitlements --sign "${identity:--}" "$app"
codesign --verify --deep --strict "$app"
echo "Built $PWD/$app"
