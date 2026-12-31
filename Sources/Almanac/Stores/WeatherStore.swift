import AlmanacCore
import AppKit
import CoreLocation
import Observation

struct Place: Codable, Equatable, Hashable {
    var name: String
    var latitude: Double, longitude: Double
}

@MainActor @Observable
final class WeatherStore {
    enum Status: Equatable { case idle, loading, ready, needsPlace, failed(String) }

    private(set) var status = Status.idle
    private(set) var place: Place?
    private(set) var updated: Date?
    var usesCurrentLocation: Bool {
        didSet { UserDefaults.standard.set(!usesCurrentLocation, forKey: "manualPlace") }
    }
    var unit: TemperatureUnit {
        didSet { UserDefaults.standard.set(unit.rawValue, forKey: "temperatureUnit") }
    }
    /// Where clicking the weather goes for more detail.
    var detailsSite: WeatherSite {
        didSet { UserDefaults.standard.set(detailsSite.rawValue, forKey: "weatherDetailsSite") }
    }
    @ObservationIgnored private var lastOpenedDetails = Date.distantPast

    private var recent: [DayKey: DayWeather] = [:]     // last 3 months + 16-day forecast
    private var history: [DayKey: DayWeather] = [:]    // archive records
    private var hours: [DayKey: [HourWeather]] = [:]
    private var climate: Climatology?
    @ObservationIgnored private var requestedYears: Set<Int> = []
    @ObservationIgnored private let locator = Locator()
    /// Changes with the place, so replies for a previous place are dropped.
    @ObservationIgnored private var generation = 0
    /// The generation a load is running for, so a second one isn't started alongside it.
    @ObservationIgnored private var loadingGeneration: Int?
    /// Failed loads in a row and when the last load began, to space out retries.
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var lastAttempt: Date?

    init(demo: Bool) {
        let d = UserDefaults.standard
        usesCurrentLocation = !demo && !d.bool(forKey: "manualPlace")
        detailsSite = d.string(forKey: "weatherDetailsSite").flatMap(WeatherSite.init) ?? .weatherChannel
        unit = d.string(forKey: "temperatureUnit").flatMap(TemperatureUnit.init)
            ?? (Locale.current.measurementSystem == .us ? .fahrenheit : .celsius)
        place = d.data(forKey: "place").flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
        if demo, place == nil { place = Place(name: "San Francisco", latitude: 37.77, longitude: -122.42) }
    }

    /// Shows a forecast response without asking the service for one, so that
    /// previews and screenshots have weather in them.
    func show(forecast data: Data) throws {
        let parsed = try OpenMeteo.parse(data, today: DayKey(.now, calendar: .current))
        recent = parsed.days
        hours = parsed.hours
        updated = .now
        status = .ready
    }

    // MARK: Reading

    /// Best available weather for a day: forecast or record first, then what's typical.
    func day(_ date: Date) -> DayWeather? {
        let key = DayKey(date, calendar: .current)
        return recent[key] ?? history[key] ?? climate?.typical(for: key)
    }

    func hours(_ date: Date) -> [HourWeather] { hours[DayKey(date, calendar: .current)] ?? [] }

    /// The fuller forecast for the current place, on the chosen site. Nil until a place is set.
    var detailsURL: URL? {
        place.flatMap { detailsSite.url(latitude: $0.latitude, longitude: $0.longitude) }
    }

    func openDetails() {
        // A double click is two clicks: don't open it twice.
        guard let url = detailsURL, Date.now.timeIntervalSince(lastOpenedDetails) > 1 else { return }
        lastOpenedDetails = .now
        NSWorkspace.shared.open(url)
    }

    // MARK: Loading

    func start() async {
        if place != nil { await refresh() }
        if usesCurrentLocation { await locate() }
        if place == nil { status = .needsPlace }
    }

    /// Switches to the current location. Returns false, leaving the place as it was,
    /// if the location can't be had (Location Services off or denied, no fix).
    @discardableResult
    func locate() async -> Bool {
        let wasCurrent = usesCurrentLocation
        usesCurrentLocation = true
        if place == nil { status = .loading }
        do {
            let p = try await locator.locate()
            // A city chosen while this was waiting wins.
            guard usesCurrentLocation else { return true }
            // Ignore jitter: a few kilometres doesn't change the weather, but would reload it all.
            if let old = place, abs(old.latitude - p.latitude) < 0.05, abs(old.longitude - p.longitude) < 0.05 {
                await refreshIfStale()
            } else {
                await use(p)
            }
            return true
        } catch {
            // Don't claim to follow the current location when a chosen city is still showing.
            if !wasCurrent { usesCurrentLocation = false }
            if place == nil { status = .needsPlace }
            return false
        }
    }

    func choose(_ p: Place) async {
        usesCurrentLocation = false
        await use(p)
    }

    private func use(_ p: Place) async {
        if p != place {
            generation += 1
            place = p
            UserDefaults.standard.set(try? JSONEncoder().encode(p), forKey: "place")
            recent = [:]; history = [:]; hours = [:]; climate = nil; requestedYears = []; updated = nil
            failures = 0; lastAttempt = nil
        }
        await refresh()
    }

    /// Called every few seconds. Reloads half an hour after the last success, and
    /// after a failure waits longer each time before trying again.
    func refreshIfStale() async {
        guard place != nil else { return }
        let due: Bool
        if failures > 0, let lastAttempt {
            due = Date.now.timeIntervalSince(lastAttempt) >= RetryDelay.seconds(afterFailures: failures)
        } else {
            due = updated.map { Date.now.timeIntervalSince($0) > 1800 } ?? true
        }
        if due { await refresh() }
    }

    /// Loads now, unless a load for this place is already running.
    func refresh() async {
        guard let place, loadingGeneration != generation else { return }
        let gen = generation
        loadingGeneration = gen
        defer { if loadingGeneration == gen { loadingGeneration = nil } }
        lastAttempt = .now
        status = .loading
        async let climateLoad: Void = loadClimate(place, gen)
        let saved = Self.cacheFile(place, "forecast")
        // Start from the last forecast, if it's recent, while the new one loads.
        if recent.isEmpty, let made = try? saved.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           Date.now.timeIntervalSince(made) < 2 * 86_400, let data = try? Data(contentsOf: saved),
           let parsed = try? OpenMeteo.parse(data, today: DayKey(.now, calendar: .current)) {
            recent = parsed.days
            hours = parsed.hours
        }
        do {
            let data = try await fetch("https://api.open-meteo.com/v1/forecast", place, [
                "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,"
                    + "apparent_temperature_max,apparent_temperature_min,wind_speed_10m_max,uv_index_max,precipitation_sum",
                "hourly": "temperature_2m,weather_code,precipitation_probability,is_day",
                "forecast_days": "16", "past_days": "92",
            ])
            let parsed = try OpenMeteo.parse(data, today: DayKey(.now, calendar: .current))
            guard gen == generation else { return }
            recent = parsed.days
            hours = parsed.hours
            updated = .now
            failures = 0
            status = .ready
            Self.write(data, to: saved)
        } catch {
            guard gen == generation else { return }
            failures += 1
            status = .failed(error.localizedDescription)
        }
        await climateLoad
    }

    /// Five full years of records: actual weather for those years, and the basis
    /// for "typical" values. Cached on disk since the past doesn't change.
    private func loadClimate(_ place: Place, _ gen: Int) async {
        guard climate == nil else { return }
        let year = Calendar(identifier: .gregorian).component(.year, from: .now)
        let span = (year - 5)...(year - 1)
        guard let days = try? await records(place, years: span), gen == generation else { return }
        history.merge(days) { $1 }
        requestedYears.formUnion(span)
        climate = Climatology(history: days)
        await ensureHistory(year)
    }

    /// Loads real records for a year the user has navigated to, if there are any.
    func ensureHistory(_ year: Int) async {
        let now = Calendar(identifier: .gregorian).component(.year, from: .now)
        // Wait for the five-year load first, which covers the common cases.
        guard let place, climate != nil, (1940...now).contains(year), requestedYears.insert(year).inserted else { return }
        let gen = generation
        if let days = try? await records(place, years: year...year) {
            if gen == generation { history.merge(days) { $1 } }
        } else if gen == generation {
            requestedYears.remove(year)
        }
    }

    private func records(_ place: Place, years: ClosedRange<Int>) async throws -> [DayKey: DayWeather] {
        let cal = Calendar(identifier: .gregorian)
        let today = DayKey(.now, calendar: .current)
        let complete = years.upperBound < today.year
        let end = complete ? "\(years.upperBound)-12-31"
            : DayKey(cal.date(byAdding: .day, value: -3, to: .now)!, calendar: .current).iso
        guard end >= "\(years.lowerBound)-01-01" else { return [:] }

        // The archive runs a few days behind, so early in January the year just ended
        // still lacks its last days. Only a reply that reaches 31 December is kept for good.
        let last = DayKey(year: years.upperBound, month: 12, day: 31)
        let file = Self.cacheFile(place, "\(years.lowerBound)-\(years.upperBound)")
        let cached = complete ? (try? Data(contentsOf: file)).flatMap { try? OpenMeteo.parse($0, today: today).days } : nil
        if let cached, cached[last] != nil { return cached }

        let data: Data
        do {
            data = try await fetch("https://archive-api.open-meteo.com/v1/archive", place, [
                "daily": "weather_code,temperature_2m_max,temperature_2m_min",
                "start_date": "\(years.lowerBound)-01-01", "end_date": end,
            ])
        } catch {
            // An incomplete copy from an earlier run is better than nothing while offline.
            if let cached { return cached }
            throw error
        }
        let parsed = try OpenMeteo.parse(data, today: today)
        if complete, parsed.days[last] != nil { Self.write(data, to: file) }
        return parsed.days
    }

    private static func cacheFile(_ place: Place, _ name: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AlmanacWeather", isDirectory: true)
            .appendingPathComponent(String(format: "%.2f_%.2f_", place.latitude, place.longitude) + name + ".json")
    }

    private static func write(_ data: Data, to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func fetch(_ base: String, _ place: Place, _ query: [String: String]) async throws -> Data {
        var c = URLComponents(string: base)!
        c.queryItems = [
            // Two decimals is about a kilometre: enough for weather, less precise than GPS.
            URLQueryItem(name: "latitude", value: String(format: "%.2f", place.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", place.longitude)),
            URLQueryItem(name: "timezone", value: "auto"),
        ] + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return try await Self.get(c.url!)
    }

    /// Replies normally take well under a second, but some connections to the service
    /// never answer, so give up on those quickly and try again on a new one.
    private static func get(_ url: URL) async throws -> Data {
        for timeout in [4.0, 8, 20] {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            do {
                let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: timeout))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                return data
            } catch let error as URLError where error.code == .timedOut || error.code == .networkConnectionLost {
                continue
            }
        }
        throw URLError(.timedOut)
    }

    // MARK: City search

    static func searchPlaces(_ text: String) async -> [Place] {
        struct Reply: Decodable {
            struct Item: Decodable { let name: String, latitude: Double, longitude: Double, admin1: String?, country: String? }
            let results: [Item]?
        }
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: text), .init(name: "count", value: "8"),
                        .init(name: "language", value: Locale.current.language.languageCode?.identifier ?? "en")]
        guard let data = try? await get(c.url!), let r = try? JSONDecoder().decode(Reply.self, from: data) else { return [] }
        return (r.results ?? []).map {
            Place(name: [$0.name, $0.admin1, $0.country].compactMap { $0 }.joined(separator: ", "),
                  latitude: $0.latitude, longitude: $0.longitude)
        }
    }
}

/// One-shot current location.
@MainActor
private final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation, Error>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func locate() async throws -> Place {
        let l: CLLocation = try await withCheckedThrowingContinuation { c in
            waiting.append(c)
            proceed()
        }
        let mark = try? await CLGeocoder().reverseGeocodeLocation(l).first
        func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        return Place(name: mark?.locality ?? mark?.name ?? "Current Location",
                     latitude: round2(l.coordinate.latitude), longitude: round2(l.coordinate.longitude))
    }

    private func proceed() {
        guard !waiting.isEmpty else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: finish(.failure(CLError(.denied)))
        default: manager.requestLocation()
        }
    }

    private func finish(_ r: Result<CLLocation, Error>) {
        let w = waiting
        waiting = []
        w.forEach { $0.resume(with: r) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        MainActor.assumeIsolated { proceed() }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        MainActor.assumeIsolated { if let last = l.last { finish(.success(last)) } }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(.failure(error)) }
    }
}
