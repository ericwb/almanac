import AlmanacCore
import SwiftUI

extension Condition {
    func symbol(isDay: Bool = true) -> String {
        switch self {
        case .clear: isDay ? "sun.max.fill" : "moon.stars.fill"
        case .partlyCloudy: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: "cloud.fill"
        case .fog: "cloud.fog.fill"
        case .drizzle: "cloud.drizzle.fill"
        case .rain: "cloud.rain.fill"
        case .sleet: "cloud.sleet.fill"
        case .snow: "cloud.snow.fill"
        case .thunderstorm: "cloud.bolt.rain.fill"
        }
    }

    /// Layer colours. The system multicolour clouds are white, which vanishes on
    /// a white calendar, so clouds are drawn grey instead.
    func palette(isDay: Bool) -> (Color, Color, Color) {
        let cloud = Color(nsColor: .systemGray)
        let sun = isDay ? Color.yellow : Color.indigo
        switch self {
        case .clear: return (sun, isDay ? .yellow : .yellow, sun)
        case .partlyCloudy: return (cloud, sun, sun)
        case .cloudy: return (cloud, cloud, cloud)
        case .fog: return (cloud, cloud.opacity(0.6), cloud)
        case .drizzle, .rain: return (cloud, .blue, .blue)
        case .sleet, .snow: return (cloud, .cyan, .cyan)
        case .thunderstorm: return (cloud, .orange, .blue)
        }
    }
}

struct ConditionIcon: View {
    let condition: Condition
    var isDay = true
    var muted = false

    var body: some View {
        let image = Image(systemName: condition.symbol(isDay: isDay))
        if muted {
            image.symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
        } else {
            let p = condition.palette(isDay: isDay)
            image.symbolRenderingMode(.palette).foregroundStyle(p.0, p.1, p.2)
        }
    }
}

/// Compact weather for one day: icon, high, low. Typical (not forecast) values are muted.
/// Clicking it shows the day's weather in full, in a popover, unless `linked` is off.
struct WeatherBadge: View {
    @Environment(AppModel.self) private var model
    let date: Date
    var large = false
    var dimmed = false
    var linked = true
    @State private var showsDetails = false

    var body: some View {
        if let w = model.weather.day(date) {
            let unit = model.weather.unit, typical = w.source == .typical
            let link = linked
            ViewThatFits(in: .horizontal) {
                content(w, unit, showLow: true)
                content(w, unit, showLow: false)
                ConditionIcon(condition: w.condition, muted: typical)
            }
            .font(.system(size: large ? 13 : 11).monospacedDigit())
            .opacity(dimmed ? 0.5 : typical ? 0.75 : 1)
            .help(w.summary(unit) + (link ? ". Click for details." : ""))
            .contentShape(Rectangle())
            .gesture(TapGesture().onEnded { showsDetails = true }, including: link ? .all : .none)
            .pointerStyle(link ? .link : .default)
            .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(date, format: .dateTime.weekday(.wide).month(.wide).day()).font(.headline)
                    DayWeatherPanel(date: date)
                }
                .padding(16)
                .frame(width: 290)
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(w.summary(unit))
            .accessibilityAddTraits(link ? .isButton : [])
            .accessibilityAction { if link { showsDetails = true } }
        }
    }

    private func content(_ w: DayWeather, _ unit: TemperatureUnit, showLow: Bool) -> some View {
        HStack(spacing: 3) {
            ConditionIcon(condition: w.condition, muted: w.source == .typical)
                .font(.system(size: large ? 16 : 11))
            Text(unit.format(w.high))
                .foregroundStyle(w.source == .typical ? .secondary : .primary)
            if showLow { Text(unit.format(w.low)).foregroundStyle(.secondary) }
        }
        .fixedSize()
    }
}

extension DayWeather {
    func summary(_ unit: TemperatureUnit) -> String {
        let temps = "high \(unit.format(high)), low \(unit.format(low))"
        switch source {
        case .typical:
            let wet = precipitationChance.map { ", wet \($0)% of the time" } ?? ""
            return "Typical for this date: \(condition.label.lowercased()), \(temps)\(wet)"
        case .forecast:
            let wet = precipitationChance.map { ", \($0)% chance of precipitation" } ?? ""
            return "Forecast: \(condition.label.lowercased()), \(temps)\(wet)"
        case .observed: return "Recorded: \(condition.label.lowercased()), \(temps)"
        }
    }
}

/// Place name and state of the weather data, next to the Today buttons.
struct WeatherStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let w = model.weather
        Button { model.showsPlacePicker = true } label: {
            switch w.status {
            case .needsPlace: Label("Set Weather Location…", systemImage: "location.slash")
            case .failed: Label("Weather Unavailable", systemImage: "exclamationmark.icloud")
            case .loading where w.place == nil: Label("Finding Location…", systemImage: "location")
            default:
                if let p = w.place {
                    Label(p.name.split(separator: ",").first.map(String.init) ?? p.name,
                          systemImage: w.usesCurrentLocation ? "location.fill" : "mappin.and.ellipse")
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .font(.callout)
        .help(help)
        .padding(.trailing, 8)
    }

    private var help: String {
        switch model.weather.status {
        case .failed(let m): "\(m) Choose View > Refresh Weather to try again."
        default: model.weather.updated.map { "Weather updated \($0.formatted(date: .omitted, time: .shortened)). Click to change location." }
            ?? "Choose the location to show weather for"
        }
    }
}

struct PlacePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var results: [Place] = []
    @State private var locating = false
    @State private var locationFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Weather Location").font(.headline)
            Button("Use Current Location", systemImage: "location.fill") {
                locating = true
                locationFailed = false
                Task {
                    // Stay open until the location is known, so a failure can be shown here.
                    if await model.weather.locate() { dismiss() } else { locationFailed = true }
                    locating = false
                }
            }
            .disabled(locating)
            if locationFailed {
                Text("Almanac couldn’t get your location. Check that Location Services is on, and allowed for Almanac, in System Settings > Privacy & Security.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Open Location Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link).font(.caption)
            }
            TextField("Search for a city", text: $text).textFieldStyle(.roundedBorder)
            List(results, id: \.self) { p in
                Button { Task { await model.weather.choose(p) }; dismiss() } label: {
                    Text(p.name).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 200)
            HStack {
                Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!).font(.caption)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .task(id: text) {
            guard text.count > 1 else { results = []; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = await WeatherStore.searchPlaces(text)
            if !Task.isCancelled { results = found }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var weather = model.weather
        Form {
            Picker("Temperature:", selection: $weather.unit) {
                Text("Fahrenheit").tag(TemperatureUnit.fahrenheit)
                Text("Celsius").tag(TemperatureUnit.celsius)
            }
            .pickerStyle(.radioGroup)
            Picker("Full forecast link:", selection: $weather.detailsSite) {
                ForEach(WeatherSite.allCases) { Text($0.title).tag($0) }
            }
            .help("Where the “Full Forecast” link in the weather details goes")
            LabeledContent("Location:") { Text(weather.place?.name ?? "Not set") }
            Text("Change the location by clicking its name above the calendar. Muted weather shows what’s typical for a date, averaged from the last five years.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!).font(.caption)
        }
        .padding(24)
        .frame(width: 400)
    }
}
