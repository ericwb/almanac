import Foundation

/// How an event repeats, as far as the editor can show it: every so many days, weeks,
/// months or years, on chosen weekdays if weekly, for ever or up to an end.
public struct RepeatRule: Equatable, Sendable {
    public enum Unit: Int, CaseIterable, Identifiable, Sendable {
        case day, week, month, year
        public var id: Self { self }

        public func name(_ count: Int) -> String {
            let one = count == 1
            switch self {
            case .day: return one ? "day" : "days"
            case .week: return one ? "week" : "weeks"
            case .month: return one ? "month" : "months"
            case .year: return one ? "year" : "years"
            }
        }
    }

    public enum End: Equatable, Sendable {
        case never
        /// That many times in all, the first one included.
        case after(Int)
        /// The last day it can fall on.
        case on(Date)
    }

    public var unit: Unit
    public var every: Int
    /// For weekly repeats: 1 is Sunday, 7 is Saturday. Empty means the weekday the event is on.
    public var weekdays: Set<Int>
    public var end: End

    public init(unit: Unit = .week, every: Int = 1, weekdays: Set<Int> = [], end: End = .never) {
        self.unit = unit; self.every = every; self.weekdays = weekdays; self.end = end
    }

    /// "Every 2 weeks on Mon, Wed, 10 times". Weekday names come from `calendar`.
    public func summary(calendar: Calendar = .current) -> String {
        var out = every == 1 ? "Every \(unit.name(1))" : "Every \(every) \(unit.name(every))"
        if unit == .week, !weekdays.isEmpty {
            let names = calendar.shortWeekdaySymbols
            // In the order the week runs for this calendar.
            let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
            out += " on " + order.filter(weekdays.contains).map { names[$0 - 1] }.joined(separator: ", ")
        }
        switch end {
        case .never: break
        case .after(let n): out += n == 1 ? ", once" : ", \(n) times"
        case .on(let d):
            let f = DateFormatter()
            f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = calendar.locale ?? .current
            f.dateStyle = .medium
            out += ", until \(f.string(from: d))"
        }
        return out
    }
}

/// When an alert goes off, as seconds before the event starts (negative: after). An
/// all-day event starts at midnight, so its alerts are given a time of day: 9 AM.
public enum AlertOffset {
    public enum Unit: Int, CaseIterable, Identifiable, Sendable {
        case minutes, hours, days
        public var id: Self { self }
        public var seconds: TimeInterval { [60, 3600, 86_400][rawValue] }
        public func name(_ count: Int) -> String {
            let one = count == 1
            switch self {
            case .minutes: return one ? "minute" : "minutes"
            case .hours: return one ? "hour" : "hours"
            case .days: return one ? "day" : "days"
            }
        }
    }

    public static func presets(allDay: Bool) -> [(label: String, before: TimeInterval)] {
        if allDay {
            return [("On day of event (9 AM)", -9 * 3600), ("1 day before (9 AM)", 15 * 3600),
                    ("2 days before (9 AM)", 39 * 3600), ("1 week before", 7 * 86_400)]
        }
        return [("At time of event", 0), ("5 minutes before", 300), ("10 minutes before", 600),
                ("15 minutes before", 900), ("30 minutes before", 1800), ("1 hour before", 3600),
                ("2 hours before", 7200), ("1 day before", 86_400), ("2 days before", 172_800),
                ("1 week before", 604_800)]
    }

    public static func isPreset(_ before: TimeInterval, allDay: Bool) -> Bool {
        presets(allDay: allDay).contains { $0.before == before }
    }

    /// The preset's name, or "45 minutes before", "2 hours after".
    public static func label(_ before: TimeInterval, allDay: Bool) -> String {
        if let p = presets(allDay: allDay).first(where: { $0.before == before }) { return p.label }
        let (count, unit) = split(before)
        if count == 0 { return "At start of event" }
        return "\(count) \(unit.name(count)) \(before < 0 ? "after" : "before")"
    }

    /// The largest unit that divides it exactly: 5400 seconds is 90 minutes, 7200 is 2 hours.
    public static func split(_ before: TimeInterval) -> (count: Int, unit: Unit) {
        let s = abs(before).rounded()
        for unit in [Unit.days, .hours] where s >= unit.seconds && s.truncatingRemainder(dividingBy: unit.seconds) == 0 {
            return (Int(s / unit.seconds), unit)
        }
        return (Int((s / 60).rounded()), .minutes)
    }

    public static func join(_ count: Int, _ unit: Unit) -> TimeInterval {
        TimeInterval(max(0, count)) * unit.seconds
    }
}

/// The time zones to choose from, grouped by the part of the world they are filed under.
public enum ZoneList {
    public struct Region: Identifiable, Sendable {
        public let name: String
        public let zones: [(id: String, place: String)]
        public var id: String { name }
    }

    /// "America/Argentina/Buenos_Aires" is Buenos Aires.
    public static func place(_ id: String) -> String {
        (id.split(separator: "/").last.map(String.init) ?? id).replacingOccurrences(of: "_", with: " ")
    }

    public static func regions(_ ids: [String] = TimeZone.knownTimeZoneIdentifiers) -> [Region] {
        var groups: [String: [(id: String, place: String)]] = [:]
        for id in ids {
            let parts = id.split(separator: "/")
            groups[parts.count > 1 ? String(parts[0]) : "Other", default: []].append((id, place(id)))
        }
        return groups.keys.sorted { ($0 == "Other" ? 1 : 0, $0) < ($1 == "Other" ? 1 : 0, $1) }
            .map { Region(name: $0, zones: groups[$0]!.sorted { $0.place < $1.place }) }
    }

    /// The wall-clock time `date` shows in `old`, as a moment in `new`: 3 PM stays 3 PM.
    public static func keepingClock(_ date: Date, from old: TimeZone, to new: TimeZone) -> Date {
        let moved = date.addingTimeInterval(TimeInterval(old.secondsFromGMT(for: date) - new.secondsFromGMT(for: date)))
        // The offset can differ at the new moment, across a daylight-saving change.
        let drift = new.secondsFromGMT(for: moved) - new.secondsFromGMT(for: date)
        return moved.addingTimeInterval(TimeInterval(-drift))
    }
}
