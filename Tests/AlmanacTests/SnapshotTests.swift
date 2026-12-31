import AlmanacCore
import SwiftUI
import XCTest
@testable import Almanac

/// Draws the app's views with the sample calendars and made-up weather, to check
/// that each one lays out and paints. Set SNAPSHOT_DIR to keep the pictures: CI
/// does, and uploads them as the "Almanac-screenshots" artifact, so a change to
/// the interface can be looked at without building the app.
@MainActor
final class SnapshotTests: XCTestCase {
    private var model: AppModel!
    private let cal = Calendar.current

    override func setUp() async throws {
        model = AppModel(demo: true, pasteboard: .withUniqueName())
        try model.weather.show(forecast: Self.sampleForecast())
    }

    func testMainViews() async throws {
        for mode in ViewMode.allCases {
            model.mode = mode
            model.modeChanged()
            try await snap(mode.rawValue, window(), size: CGSize(width: 1180, height: 760))
        }
        model.mode = .week
        model.modeChanged()
        model.highlighted = model.events.events.first { $0.title == "Lunch" }?.id
        try await snap("Week-dark", window(), size: CGSize(width: 1180, height: 760), dark: true)
        model.highlighted = nil
        model.mode = .month
        model.modeChanged()
        try await snap("Month-dark", window(), size: CGSize(width: 1180, height: 760), dark: true)
    }

    func testSearchResults() async throws {
        model.mode = .month
        model.searchText = "stand"
        // Long enough for the search, which waits for typing to pause, and its scroll.
        try await snap("Search", window(), size: CGSize(width: 1180, height: 760), wait: 900)
    }

    func testEventPanels() async throws {
        let yoga = try XCTUnwrap(model.events.events.first { $0.title == "Yoga" })
        let planning = try XCTUnwrap(model.events.events.first { $0.title == "Planning" })
        try await snap("Details", EventDetails(event: yoga))
        try await snap("Details-guests", EventDetails(event: planning))
        try await snap("Editor", EventEditor(draft: EventDraft(yoga)))

        // Every row the editor has: the sample calendars hide the ones they can't keep.
        var full = EventDraft(yoga)
        full.setTimeZone(try XCTUnwrap(TimeZone(identifier: "America/New_York")))
        full.recurrence = .custom
        full.rule = RepeatRule(unit: .week, every: 2, weekdays: [2, 4], end: .after(10))
        full.alert = .before(900)
        full.secondAlert = .before(2700)
        try await snap("Editor-options", EventEditor(draft: full, allFields: true, height: 900))
        var day = EventDraft(try XCTUnwrap(model.events.events.first { $0.title == "Portland trip" }))
        day.recurrence = .yearly
        day.rule.end = .on(cal.adding(days: 800, to: day.start))
        day.alert = .before(15 * 3600)
        try await snap("Editor-all-day", EventEditor(draft: day, allFields: true, height: 760))
    }

    func testWeatherPanels() async throws {
        let today = cal.startOfDay(for: .now)
        // What clicking the weather in a day's header shows.
        let details = VStack(alignment: .leading, spacing: 10) {
            Text(today, format: .dateTime.weekday(.wide).month(.wide).day()).font(.headline)
            DayWeatherPanel(date: today)
        }
        .padding(14)
        .frame(width: 290)
        try await snap("Weather-details", details)
        try await snap("Settings", SettingsView())
        try await snap("Place-picker", PlacePicker())
    }

    // MARK: Drawing

    /// The window's content without the toolbar, which only a real window has.
    private func window() -> some View {
        HStack(spacing: 0) {
            SidebarView().frame(width: 220)
            Divider()
            VStack(spacing: 0) {
                HeaderView()
                switch model.mode {
                case .day: DayView()
                case .week: WeekView(days: cal.week(startingAt: model.weekStart))
                case .month: MonthView()
                case .year: YearView()
                }
            }
            if !model.searchText.isEmpty {
                Divider()
                SearchResults().frame(width: 260)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    /// Draws `view` at `size`, or at the size it asks for, and fails if nothing was painted.
    private func snap(_ name: String, _ view: some View, size: CGSize? = nil, dark: Bool = false, wait: Int = 400) async throws {
        let host = NSHostingView(rootView: view.environment(model!).background(Color(nsColor: .windowBackgroundColor)))
        let frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = frame
        try await Task.sleep(for: .milliseconds(wait))
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.bounds.height, 100, name)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), name)
        host.cacheDisplay(in: host.bounds, to: rep)
        XCTAssertGreaterThan(Self.colors(in: rep), 3, "\(name) is blank")
        if let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]), name)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    /// How many different colours a coarse grid of the picture's points has.
    private static func colors(in rep: NSBitmapImageRep) -> Int {
        var seen = Set<[Int]>()
        for x in stride(from: 0, to: rep.pixelsWide, by: 7) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: 7) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                seen.insert([c.redComponent, c.greenComponent, c.blueComponent].map { Int($0 * 255) })
            }
        }
        return seen.count
    }

    // MARK: Weather

    /// A forecast response like Open-Meteo's, for the two weeks either side of today.
    private static func sampleForecast() throws -> Data {
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        let codes = [0, 1, 2, 3, 61, 2, 0, 45, 63, 1, 0, 80, 3, 2]
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd"
        var daily: [String: [Any]] = [:], hourly: [String: [Any]] = [:]
        for offset in -14...14 {
            let day = stamp.string(from: cal.adding(days: offset, to: today))
            let i = offset + 14, code = codes[i % codes.count], wet = code >= 60
            let high = 14.0 + Double(i * 5 % 9), low = high - 6
            daily["time", default: []].append(day)
            daily["weather_code", default: []].append(code)
            daily["temperature_2m_max", default: []].append(high)
            daily["temperature_2m_min", default: []].append(low)
            daily["precipitation_probability_max", default: []].append(wet ? 80 : 10)
            daily["sunrise", default: []].append("\(day)T07:21")
            daily["sunset", default: []].append("\(day)T17:02")
            daily["apparent_temperature_max", default: []].append(high - 1.5)
            daily["apparent_temperature_min", default: []].append(low - 2)
            daily["wind_speed_10m_max", default: []].append(9.0 + Double(i % 5) * 4)
            daily["uv_index_max", default: []].append(1.0 + Double(i % 6))
            daily["precipitation_sum", default: []].append(wet ? 6.4 : 0.0)
            for hour in 0..<24 {
                let light = (8...16).contains(hour)
                hourly["time", default: []].append(String(format: "%@T%02d:00", day, hour))
                hourly["temperature_2m", default: []].append(low + 6 * max(0, 1 - abs(Double(hour) - 14) / 8))
                hourly["weather_code", default: []].append(code)
                hourly["precipitation_probability", default: []].append(wet ? 70 : 5)
                hourly["is_day", default: []].append(light ? 1 : 0)
            }
        }
        return try JSONSerialization.data(withJSONObject: ["daily": daily, "hourly": hourly])
    }
}
