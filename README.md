# Almanac

A native macOS calendar, modelled on Apple's Calendar, that shows the weather on every day.
It reads and writes the same calendars as Calendar.app, through EventKit. Requires macOS 15.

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

## Layout

- `Sources/AlmanacCore`: date maths, event layout and weather parsing, no UI
- `Sources/DockIcon`: the weekday-and-date icon, drawn by the app while it runs
- `DockPlugin`: loaded by the Dock to keep that icon current when the app is closed
- `Sources/Almanac/Stores`: EventKit, weather, location and app state
- `Sources/Almanac/Views`: SwiftUI views
