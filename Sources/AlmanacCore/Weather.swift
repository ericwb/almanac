import Foundation

public enum Condition: String, Codable, CaseIterable, Sendable {
    case clear, partlyCloudy, cloudy, fog, drizzle, rain, sleet, snow, thunderstorm

    /// WMO weather interpretation codes, as used by Open-Meteo.
    public init(wmo code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 2: self = .partlyCloudy
        case 45, 48: self = .fog
        case 51, 53, 55: self = .drizzle
        case 56, 57, 66, 67: self = .sleet
        case 61, 63, 65, 80, 81, 82: self = .rain
        case 71, 73, 75, 77, 85, 86: self = .snow
        case 95...99: self = .thunderstorm
        default: self = .cloudy
        }
    }

    public var label: String {
        switch self {
        case .clear: "Clear"
        case .partlyCloudy: "Partly cloudy"
        case .cloudy: "Cloudy"
        case .fog: "Fog"
        case .drizzle: "Drizzle"
        case .rain: "Rain"
        case .sleet: "Freezing rain"
        case .snow: "Snow"
        case .thunderstorm: "Thunderstorms"
        }
    }

    public var isWet: Bool {
        switch self {
        case .clear, .partlyCloudy, .cloudy, .fog: false
        default: true
        }
    }
}

public struct DayWeather: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable { case observed, forecast, typical }
    public var condition: Condition
    public var high: Double, low: Double      // °C
    public var precipitationChance: Int?      // %
    public var sunrise: String?, sunset: String?   // "HH:mm" at the place
    public var source: Source
    // Further detail, where the service has it (forecast and recent days).
    public var feelsHigh: Double?, feelsLow: Double?   // °C
    public var windMax: Double?                         // km/h
    public var uvIndex: Double?
    public var precipitation: Double?                   // mm

    public init(condition: Condition, high: Double, low: Double, precipitationChance: Int? = nil,
                sunrise: String? = nil, sunset: String? = nil, source: Source,
                feelsHigh: Double? = nil, feelsLow: Double? = nil, windMax: Double? = nil,
                uvIndex: Double? = nil, precipitation: Double? = nil) {
        self.condition = condition; self.high = high; self.low = low
        self.precipitationChance = precipitationChance
        self.sunrise = sunrise; self.sunset = sunset; self.source = source
        self.feelsHigh = feelsHigh; self.feelsLow = feelsLow; self.windMax = windMax
        self.uvIndex = uvIndex; self.precipitation = precipitation
    }

    /// The usual name for a UV index: "Low" up to 2, then Moderate, High, Very high, Extreme.
    public static func uvLabel(_ index: Double) -> String {
        switch index.rounded() {
        case ..<3: "Low"
        case ..<6: "Moderate"
        case ..<8: "High"
        case ..<11: "Very high"
        default: "Extreme"
        }
    }
}

public struct HourWeather: Codable, Equatable, Sendable {
    public let hour: Int
    public let temperature: Double
    public let condition: Condition
    public let precipitationChance: Int?
    public let isDay: Bool
}

public enum OpenMeteo {
    struct Response: Decodable {
        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
            let precipitation_probability_max: [Int?]?
            let sunrise: [String?]?
            let sunset: [String?]?
            let apparent_temperature_max: [Double?]?
            let apparent_temperature_min: [Double?]?
            let wind_speed_10m_max: [Double?]?
            let uv_index_max: [Double?]?
            let precipitation_sum: [Double?]?
        }
        struct Hourly: Decodable {
            let time: [String]
            let temperature_2m: [Double?]
            let weather_code: [Int?]
            let precipitation_probability: [Int?]?
            let is_day: [Int?]?
        }
        let daily: Daily
        let hourly: Hourly?
    }

    public struct Parsed {
        public var days: [DayKey: DayWeather] = [:]
        public var hours: [DayKey: [HourWeather]] = [:]
    }

    /// `today` is the current day at the place: earlier days are marked observed.
    /// Days the service has no numbers for (nulls at the far end) are left out.
    public static func parse(_ data: Data, today: DayKey) throws -> Parsed {
        let r = try JSONDecoder().decode(Response.self, from: data)
        var out = Parsed()
        let d = r.daily
        for (i, t) in d.time.enumerated() {
            guard let key = DayKey(t), let code = at(d.weather_code, i),
                  let hi = at(d.temperature_2m_max, i), let lo = at(d.temperature_2m_min, i) else { continue }
            let past = key < today
            out.days[key] = DayWeather(
                condition: Condition(wmo: code), high: hi, low: lo,
                precipitationChance: past ? nil : at(d.precipitation_probability_max, i),
                sunrise: at(d.sunrise, i).map { String($0.suffix(5)) },
                sunset: at(d.sunset, i).map { String($0.suffix(5)) },
                source: past ? .observed : .forecast,
                feelsHigh: at(d.apparent_temperature_max, i), feelsLow: at(d.apparent_temperature_min, i),
                windMax: at(d.wind_speed_10m_max, i), uvIndex: at(d.uv_index_max, i),
                precipitation: at(d.precipitation_sum, i))
        }
        if let h = r.hourly {
            for (i, t) in h.time.enumerated() {
                guard let key = DayKey(t), let hour = Int(t.dropFirst(11).prefix(2)),
                      let temp = at(h.temperature_2m, i), let code = at(h.weather_code, i) else { continue }
                out.hours[key, default: []].append(HourWeather(
                    hour: hour, temperature: temp, condition: Condition(wmo: code),
                    precipitationChance: at(h.precipitation_probability, i),
                    isDay: at(h.is_day, i) != 0))
            }
        }
        return out
    }

    private static func at<T>(_ a: [T?]?, _ i: Int) -> T? {
        guard let a, a.indices.contains(i) else { return nil }
        return a[i]
    }
}

/// Where "more weather details" opens.
public enum WeatherSite: String, CaseIterable, Identifiable, Sendable {
    case weatherChannel, yr, weatherApp

    public var id: Self { self }

    public var title: String {
        switch self {
        case .weatherChannel: "weather.com"
        case .yr: "Yr (yr.no)"
        case .weatherApp: "Weather app"
        }
    }

    /// The forecast for a place. The websites take coordinates, rounded to two decimals
    /// (about a kilometre) as they are for the weather service. The Weather app has no
    /// documented way to be sent to a place, so it just opens.
    public func url(latitude: Double, longitude: Double) -> URL? {
        let at = String(format: "%.2f,%.2f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
        switch self {
        case .weatherChannel: return URL(string: "https://weather.com/weather/tenday/l/\(at)")
        case .yr: return URL(string: "https://www.yr.no/en/forecast/daily-table/\(at)")
        case .weatherApp: return URL(string: "weather://")
        }
    }
}

/// How long to wait before asking the weather service again after failed attempts.
public enum RetryDelay {
    /// 1, 2, 5, 15, then 30 minutes.
    public static func seconds(afterFailures n: Int) -> TimeInterval {
        let steps: [TimeInterval] = [60, 120, 300, 900, 1800]
        return n <= 0 ? 0 : steps[min(n, steps.count) - 1]
    }
}

/// What the weather is usually like on a date, from several years of records.
public struct Climatology: Sendable {
    private let table: [DayWeather?]   // index by ordinal - 1

    /// Averages every recorded day within `window` days of each date.
    public init(history: [DayKey: DayWeather], window: Int = 4) {
        var buckets: [[DayWeather]] = Array(repeating: [], count: 366)
        for (k, w) in history { buckets[k.ordinal - 1].append(w) }
        table = (0..<366).map { i in
            let near = (-window...window).flatMap { buckets[(i + $0 + 366) % 366] }
            guard near.count >= window * 2 else { return nil }
            let n = Double(near.count)
            let wet = near.filter(\.condition.isWet)
            // Wet only if most days are; otherwise the commonest dry sky.
            let pool = wet.count * 2 > near.count ? wet : near.filter { !$0.condition.isWet }
            let counts = Dictionary(grouping: pool, by: \.condition).mapValues(\.count)
            let common = Condition.allCases.max { counts[$0, default: 0] < counts[$1, default: 0] }!
            return DayWeather(
                condition: common,
                high: near.reduce(0) { $0 + $1.high } / n,
                low: near.reduce(0) { $0 + $1.low } / n,
                precipitationChance: Int((Double(wet.count) / n * 100).rounded()),
                source: .typical)
        }
    }

    public func typical(for key: DayKey) -> DayWeather? { table[key.ordinal - 1] }
}

public enum TemperatureUnit: String, CaseIterable, Codable, Sendable {
    case fahrenheit, celsius
    public func format(_ celsius: Double) -> String {
        let v = self == .celsius ? celsius : celsius * 9 / 5 + 32
        return "\(Int(v.rounded()))°"
    }

    /// Wind speed, given in km/h: miles per hour alongside Fahrenheit, km/h alongside Celsius.
    public func wind(_ kmh: Double) -> String {
        self == .celsius ? "\(Int(kmh.rounded())) km/h" : "\(Int((kmh / 1.609344).rounded())) mph"
    }

    /// Rain or melted snow, given in mm: inches alongside Fahrenheit, mm alongside Celsius.
    public func amount(_ mm: Double) -> String {
        if self == .celsius { return mm < 10 ? String(format: "%.1f mm", mm) : "\(Int(mm.rounded())) mm" }
        return String(format: "%.2f in", mm / 25.4)
    }
}
