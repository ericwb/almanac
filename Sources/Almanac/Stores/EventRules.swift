import AlmanacCore
import EventKit

/// Between the editor's idea of repeats and alerts and EventKit's.

extension RepeatRule {
    /// Nil if the rules say more than the editor can show: several rules, or one that
    /// picks days by their place in the month or year.
    init?(_ rules: [EKRecurrenceRule]) {
        guard rules.count == 1, let r = rules.first else { return nil }
        func none<T>(_ a: [T]?) -> Bool { a?.isEmpty ?? true }
        guard none(r.setPositions), none(r.weeksOfTheYear), none(r.daysOfTheYear),
              (r.daysOfTheMonth?.count ?? 0) <= 1, (r.monthsOfTheYear?.count ?? 0) <= 1 else { return nil }
        let unit: Unit
        switch r.frequency {
        case .daily: unit = .day
        case .weekly: unit = .week
        case .monthly: unit = .month
        case .yearly: unit = .year
        @unknown default: return nil
        }
        var weekdays: Set<Int> = []
        if let days = r.daysOfTheWeek, !days.isEmpty {
            // "The second Tuesday" has a week number; plain weekdays don't.
            guard unit == .week, days.allSatisfy({ $0.weekNumber == 0 }) else { return nil }
            weekdays = Set(days.map(\.dayOfTheWeek.rawValue))
        }
        let end: End
        if let e = r.recurrenceEnd {
            if e.occurrenceCount > 0 { end = .after(e.occurrenceCount) }
            else if let d = e.endDate { end = .on(d) }
            else { end = .never }
        } else {
            end = .never
        }
        self.init(unit: unit, every: max(1, r.interval), weekdays: weekdays, end: end)
    }

    var ek: EKRecurrenceRule {
        let frequency: EKRecurrenceFrequency = switch unit {
        case .day: .daily
        case .week: .weekly
        case .month: .monthly
        case .year: .yearly
        }
        let days = unit == .week && !weekdays.isEmpty
            ? weekdays.sorted().compactMap { EKWeekday(rawValue: $0).map { EKRecurrenceDayOfWeek($0) } } : nil
        let stop: EKRecurrenceEnd? = switch end {
        case .never: nil
        case .after(let n): EKRecurrenceEnd(occurrenceCount: max(1, n))
        // Through the end of that day.
        case .on(let d): EKRecurrenceEnd(end: Calendar.current.startOfDay(for: d).addingTimeInterval(86_399))
        }
        return EKRecurrenceRule(recurrenceWith: frequency, interval: max(1, every), daysOfTheWeek: days,
                                daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
                                daysOfTheYear: nil, setPositions: nil, end: stop)
    }
}

extension EventDraft.Alert {
    /// An event's first two alerts. If it has more, or one that isn't a time before
    /// the event (at a date, at a place), they are all kept as they are.
    static func pair(_ alarms: [EKAlarm]?) -> (EventDraft.Alert, EventDraft.Alert) {
        guard let alarms, !alarms.isEmpty else { return (.none, .none) }
        guard alarms.count <= 2, alarms.allSatisfy({ $0.absoluteDate == nil && $0.structuredLocation == nil }) else {
            return (.custom, .none)
        }
        let all = alarms.map { EventDraft.Alert.before(-$0.relativeOffset) }
        return (all[0], all.count > 1 ? all[1] : .none)
    }

    static func alarms(_ first: EventDraft.Alert, _ second: EventDraft.Alert) -> [EKAlarm] {
        var seen = Set<TimeInterval>()
        return [first, second].compactMap { a in
            // The same alert twice would only ring twice.
            guard case .before(let s) = a, seen.insert(s).inserted else { return nil }
            return EKAlarm(relativeOffset: -s)
        }
    }
}
