#!/bin/bash
# Builds and signs Almanac.app.
#
#   scripts/build-app.sh                  # this Mac's architecture → build/Almanac.app
#   ARCH=x86_64 scripts/build-app.sh      # Intel build → build/x86_64/Almanac.app
#   (cross-architecture builds, and all builds on CI, go to build/<arch>/)
#
# Environment:
#   ARCH           arm64 | x86_64 (default: this Mac's)
#   VERSION        sets CFBundleShortVersionString, e.g. 1.0.0 (default: Info.plist's)
#   BUILD_NUMBER   sets CFBundleVersion
#   SIGN_IDENTITY  codesigning identity, "-" for ad hoc (default: your first certificate, if any)
set -euo pipefail
cd "$(dirname "$0")/.."

native="$(uname -m)"
arch="${ARCH:-$native}"
case "$arch" in arm64|x86_64) ;; *) echo "ARCH must be arm64 or x86_64" >&2; exit 1 ;; esac
out=build
if [ "$arch" != "$native" ] || [ -n "${CI:-}" ]; then out="build/$arch"; fi
mkdir -p "$out"

swift build -c release --arch "$arch" --product Almanac
bin="$(swift build -c release --arch "$arch" --show-bin-path)/Almanac"
app="$out/Almanac.app"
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
if [ -n "${VERSION:-}" ]; then plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"; fi
if [ -n "${BUILD_NUMBER:-}" ]; then plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$app/Contents/Info.plist"; fi

if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ] \
    || [ Sources/DockIcon/DockIcon.swift -nt build/AppIcon.icns ]; then
    swiftc -parse-as-library scripts/make-icon.swift Sources/DockIcon/DockIcon.swift -o build/make-icon
    build/make-icon build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$app/Contents/Resources/"

# The Dock plug-in must be a loadable bundle, which SwiftPM can't produce.
plugin="$app/Contents/PlugIns/AlmanacDockTile.plugin"
target="$arch-apple-macos$minos"
sdk="$(xcrun --show-sdk-path)"
mkdir -p "$plugin/Contents/MacOS"
cp DockPlugin/Info.plist "$plugin/Contents/Info.plist"
xcrun swiftc -O -wmo -parse-as-library -swift-version 5 -module-name AlmanacDockTile -target "$target" \
    -c Sources/DockIcon/DockIcon.swift DockPlugin/AlmanacDockTile.swift -o "$out/AlmanacDockTile.o"
xcrun clang -bundle -target "$target" -isysroot "$sdk" -L"$sdk/usr/lib/swift" \
    "$out/AlmanacDockTile.o" -o "$plugin/Contents/MacOS/AlmanacDockTile"

# With a real certificate macOS remembers calendar and location permission
# across rebuilds; ad hoc builds are asked again each time.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/[0-9]+\)/ {print $2; exit}')}"
codesign --force --options runtime --sign "${identity:--}" "$plugin"
codesign --force --options runtime --entitlements Support/Almanac.entitlements --sign "${identity:--}" "$app"
codesign --verify --deep --strict "$app"
echo "Built $PWD/$app ($arch)"
