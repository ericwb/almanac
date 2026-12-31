import Foundation

public extension Calendar {
    func startOfWeek(for date: Date) -> Date {
        let day = startOfDay(for: date)
        let back = (component(.weekday, from: day) - firstWeekday + 7) % 7
        return self.date(byAdding: .day, value: -back, to: day)!
    }

    func startOfMonth(for date: Date) -> Date {
        self.date(from: dateComponents([.year, .month], from: date))!
    }

    func adding(days: Int, to date: Date) -> Date {
        self.date(byAdding: .day, value: days, to: date)!
    }

    func week(startingAt start: Date) -> [Date] {
        (0..<7).map { adding(days: $0, to: start) }
    }

    /// Whole days between two dates, ignoring time of day and DST shifts.
    func days(from a: Date, to b: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: a), to: startOfDay(for: b)).day ?? 0
    }

    /// Wall-clock minutes since midnight.
    func minuteOfDay(_ date: Date) -> Int {
        let c = dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// The date at a wall-clock minute of `day`. 1440 gives the next midnight.
    func date(onDay day: Date, minute: Int) -> Date {
        if minute >= 1440 { return adding(days: 1, to: startOfDay(for: day)) }
        let m = max(0, minute)
        return date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) ?? day
    }

    /// Moves by whole days plus wall-clock minutes, so a 9:00 event dragged
    /// across a DST change stays at 9:00.
    func shift(_ date: Date, days: Int, minutes: Int) -> Date {
        let total = minuteOfDay(date) + minutes
        let carry = Int((Double(total) / 1440).rounded(.down))
        let day = adding(days: days + carry, to: startOfDay(for: date))
        return self.date(onDay: day, minute: total - carry * 1440)
    }
}

/// A calendar day as "yyyy-MM-dd", independent of time zone. Weather for a place
/// is reported in that place's local days, so days are matched by name.
public struct DayKey: Hashable, Comparable, Codable, Sendable {
    public let year: Int, month: Int, day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year; self.month = month; self.day = day
    }

    public init(_ date: Date, calendar: Calendar) {
        // Weather days are Gregorian whatever calendar the user displays.
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        let c = g.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    public init?(_ iso: some StringProtocol) {
        let p = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        // Keys come from the weather service and from cache files, so don't trust the numbers.
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        self.init(year: p[0], month: p[1], day: p[2])
    }

    public var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }

    public static func < (a: DayKey, b: DayKey) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// 1...366 on a leap-year scale, so the same date always has the same ordinal.
    var ordinal: Int {
        let before = [0, 31, 60, 91, 121, 152, 182, 213, 244, 274, 305, 335]
        return before[min(max(month, 1), 12) - 1] + min(max(day, 1), 31)
    }
}
