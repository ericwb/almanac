#!/bin/bash
# Checks a built Almanac.app: architecture, SDK, signature, entitlements, Dock plug-in.
#   scripts/verify-app.sh build/arm64/Almanac.app arm64
set -euo pipefail
APP="$1"; ARCH="$2"
PLUGIN="$APP/Contents/PlugIns/AlmanacDockTile.plugin"
fail() { echo "$1" >&2; exit 1; }

for bin in "$APP/Contents/MacOS/Almanac" "$PLUGIN/Contents/MacOS/AlmanacDockTile"; do
  archs="$(lipo -archs "$bin")"
  [ "$archs" = "$ARCH" ] || fail "expected $ARCH binary, got $archs: $bin"
done
# An SDK older than 26 here would give the app the old window style.
sdk="$(vtool -show-build "$APP/Contents/MacOS/Almanac" | awk '$1 == "sdk" {print $2; exit}')"
[ "${sdk%%.*}" -ge 26 ] || fail "built with SDK $sdk, expected 26 or later"

codesign --verify --deep --strict --verbose=1 "$APP"
entitlements="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)"
for e in app-sandbox network.client personal-information.calendars personal-information.location; do
  grep -q "com.apple.security.$e" <<<"$entitlements" || fail "missing entitlement com.apple.security.$e"
done
plutil -lint "$APP/Contents/Info.plist" "$PLUGIN/Contents/Info.plist" >/dev/null
[ -d "$APP/Contents/PlugIns/$(plutil -extract NSDockTilePlugIn raw "$APP/Contents/Info.plist")" ] || fail "Info.plist names a Dock plug-in that isn't there"
echo "OK: $APP is a signed $ARCH build ($(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist"))"
