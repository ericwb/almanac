# Almanac

A native macOS calendar, modelled on Apple's Calendar, that shows the weather on every day.
It reads and writes the same calendars as Calendar.app, through EventKit. Requires macOS 15.

## Install

Download the disk image for your Mac from [Releases](https://github.com/ericwb/almanac/releases),
open it, and drag Almanac to Applications. Builds aren't notarized, so clear the download
quarantine once:

    xattr -dr com.apple.quarantine /Applications/Almanac.app

## Build

    ./scripts/build-app.sh && open build/Almanac.app
    swift test
    open -n build/Almanac.app --args -demo YES     # sample events, no permissions needed

## Weather

From [Open-Meteo](https://open-meteo.com/) (no key; free for non-commercial use, CC BY 4.0):

- **Past days**: recorded weather.
- **Today and the next two weeks**: the forecast, refreshed every 30 minutes.
- **Further ahead**: what's typical for the date, averaged from the last five years, shown muted.

Open-Meteo receives coordinates rounded to two decimals (about 1 km) and any city name you
search for. No calendar data leaves the Mac.

## CI and releases

- **CI** (`.github/workflows/ci.yml`) tests, builds and verifies Apple silicon and Intel apps on
  every push to `main` and every pull request, and keeps their disk images for 14 days.
- **Release** (`.github/workflows/release.yml`): push a tag to publish drag-to-install disk
  images, with SHA-256 checksums, as a GitHub Release:

      git tag v1.0.0 && git push origin v1.0.0

- `scripts/make-dmg.sh <app> <dmg>` builds the same disk image locally.

## Layout

- `Sources/AlmanacCore`: date maths, event layout and weather parsing, no UI
- `Sources/DockIcon`: the weekday-and-date icon, drawn by the app while it runs
- `DockPlugin`: loaded by the Dock to keep that icon current when the app is closed
- `Sources/Almanac/Stores`: EventKit, weather, location and app state
- `Sources/Almanac/Views`: SwiftUI views
