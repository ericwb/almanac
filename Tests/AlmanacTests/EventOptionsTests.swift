import AlmanacCore
import EventKit
import XCTest
@testable import Almanac

/// The editor's repeats, alerts and time zone against EventKit's. None of this needs
/// access to a calendar: the rules and alarms are plain objects.
@MainActor
final class EventOptionsTests: XCTestCase {
    private func days(_ numbers: [Int]) -> [EKRecurrenceDayOfWeek] {
        numbers.map { EKRecurrenceDayOfWeek(EKWeekday(rawValue: $0)!) }
    }

    private func rule(_ f: EKRecurrenceFrequency, _ interval: Int = 1, on: [Int] = [], end: EKRecurrenceEnd? = nil) -> EKRecurrenceRule {
        EKRecurrenceRule(recurrenceWith: f, interval: interval, daysOfTheWeek: on.isEmpty ? nil : days(on),
                         daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
                         setPositions: nil, end: end)
    }

    private func draft() -> EventDraft {
        let start = Calendar.current.date(onDay: .now, minute: 15 * 60)
        return EventDraft(start: start, end: start.addingTimeInterval(3600), isAllDay: false, calendarID: "home")
    }

    func testRepeatRulesAreRead() throws {
        XCTAssertEqual(RepeatRule([rule(.daily)]), RepeatRule(unit: .day))
        XCTAssertEqual(RepeatRule([rule(.weekly, 2, on: [2, 4], end: EKRecurrenceEnd(occurrenceCount: 10))]),
                       RepeatRule(unit: .week, every: 2, weekdays: [2, 4], end: .after(10)))
        let until = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(RepeatRule([rule(.monthly, 3, end: EKRecurrenceEnd(end: until))])?.end, .on(until))
        XCTAssertEqual(RepeatRule([rule(.yearly)])?.unit, .year)
    }

    func testRepeatsTheEditorCannotShowAreLeftAlone() {
        XCTAssertNil(RepeatRule([]))
        XCTAssertNil(RepeatRule([rule(.daily), rule(.weekly)]), "two rules")
        // The first Monday of the month.
        let firstMonday = EKRecurrenceRule(recurrenceWith: .monthly, interval: 1,
                                           daysOfTheWeek: [EKRecurrenceDayOfWeek(.monday, weekNumber: 1)],
                                           daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
                                           daysOfTheYear: nil, setPositions: nil, end: nil)
        XCTAssertNil(RepeatRule([firstMonday]))
        let lastWeekday = EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, daysOfTheWeek: days([2, 3, 4, 5, 6]),
                                           daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
                                           daysOfTheYear: nil, setPositions: [-1], end: nil)
        XCTAssertNil(RepeatRule([lastWeekday]))

        var d = draft()
        d.setRepeat(from: [firstMonday], weekday: 2)
        XCTAssertEqual(d.recurrence, .custom)
        XCTAssertTrue(d.repeatIsOpaque)
        XCTAssertNil(d.repeatRule, "nothing to write: the event keeps what it has")
    }

    func testRepeatRulesAreWritten() throws {
        let r = RepeatRule(unit: .week, every: 2, weekdays: [4, 2], end: .after(10)).ek
        XCTAssertEqual(r.frequency, .weekly)
        XCTAssertEqual(r.interval, 2)
        XCTAssertEqual(r.daysOfTheWeek?.map(\.dayOfTheWeek), [.monday, .wednesday])
        XCTAssertEqual(r.recurrenceEnd?.occurrenceCount, 10)
        // There and back.
        XCTAssertEqual(RepeatRule([r]), RepeatRule(unit: .week, every: 2, weekdays: [2, 4], end: .after(10)))

        // Nothing made here can be out of range for EventKit.
        let odd = RepeatRule(unit: .month, every: 0, weekdays: [3], end: .after(0)).ek
        XCTAssertEqual(odd.interval, 1)
        XCTAssertNil(odd.daysOfTheWeek, "weekdays are for weekly repeats")
        XCTAssertEqual(odd.recurrenceEnd?.occurrenceCount, 1)

        // "On" a day includes that day.
        let day = Calendar.current.startOfDay(for: .now)
        let end = try XCTUnwrap(RepeatRule(unit: .day, end: .on(day.addingTimeInterval(3600))).ek.recurrenceEnd?.endDate)
        XCTAssertTrue(Calendar.current.isDate(end, inSameDayAs: day))
        XCTAssertGreaterThan(end, day.addingTimeInterval(86_000))
    }

    func testDraftPicksTheReadyMadeRepeatWhereThereIsOne() {
        var d = draft()
        d.setRepeat(from: [rule(.weekly, 2)], weekday: 3)
        XCTAssertEqual(d.recurrence, .biweekly)
        // Weekly on the day the event is on is just weekly.
        d = draft()
        d.setRepeat(from: [rule(.weekly, on: [3])], weekday: 3)
        XCTAssertEqual(d.recurrence, .weekly)
        d = draft()
        d.setRepeat(from: [rule(.weekly, on: [2, 4])], weekday: 2)
        XCTAssertEqual(d.recurrence, .custom)
        XCTAssertFalse(d.repeatIsOpaque)
        XCTAssertEqual(d.repeatRule, RepeatRule(unit: .week, weekdays: [2, 4]))
        d = draft()
        d.setRepeat(from: [rule(.daily, 3)], weekday: 2)
        XCTAssertEqual(d.recurrence, .custom)
        XCTAssertEqual(d.repeatRule?.every, 3)
    }

    func testDraftKnowsWhenTheRepeatChanged() {
        var d = draft()
        XCTAssertFalse(d.repeatChanged)
        XCTAssertNil(d.repeatRule)
        d.rule.every = 5
        XCTAssertFalse(d.repeatChanged, "details of a repeat that isn't on")
        d.recurrence = .weekly
        XCTAssertTrue(d.repeatChanged)
        XCTAssertEqual(d.repeatRule, RepeatRule(unit: .week, every: 1), "a ready-made choice ignores the custom details")
        d.rule.end = .after(4)
        XCTAssertEqual(d.repeatRule?.end, .after(4), "but the end applies to any choice")
        d.recurrence = .custom
        d.rule = RepeatRule(unit: .day, every: 3)
        XCTAssertEqual(d.repeatRule, RepeatRule(unit: .day, every: 3))
        d.recurrence = .never
        XCTAssertFalse(d.repeatChanged)
    }

    func testAlertsAreRead() {
        typealias Alert = EventDraft.Alert
        func pair(_ alarms: [EKAlarm]?) -> [Alert] { let p = Alert.pair(alarms); return [p.0, p.1] }
        XCTAssertEqual(pair(nil), [.none, .none])
        XCTAssertEqual(pair([]), [.none, .none])
        XCTAssertEqual(pair([EKAlarm(relativeOffset: -900)]), [.before(900), .none])
        XCTAssertEqual(pair([EKAlarm(relativeOffset: -2700), EKAlarm(relativeOffset: 9 * 3600)]), [.before(2700), .before(-9 * 3600)])
        // More than the editor has rows for, or not a time before the event: kept as they are.
        XCTAssertEqual(pair((1...3).map { EKAlarm(relativeOffset: TimeInterval(-600 * $0)) }), [.custom, .none])
        XCTAssertEqual(pair([EKAlarm(absoluteDate: .now)]), [.custom, .none])
    }

    func testAlertsAreWritten() {
        typealias Alert = EventDraft.Alert
        XCTAssertEqual(Alert.alarms(.before(900), .before(86_400)).map(\.relativeOffset), [-900, -86_400])
        XCTAssertEqual(Alert.alarms(.before(900), .none).map(\.relativeOffset), [-900])
        XCTAssertEqual(Alert.alarms(.before(900), .before(900)).count, 1, "the same alert twice is one alert")
        XCTAssertTrue(Alert.alarms(.none, .none).isEmpty)

        var d = draft()
        XCTAssertFalse(d.alertsChanged)
        d.secondAlert = .before(60)
        XCTAssertTrue(d.alertsChanged)
    }

    func testChangingTheTimeZoneKeepsTheClockTime() throws {
        let home = TimeZone.current
        let other = try XCTUnwrap(TimeZone(identifier: home.identifier == "Asia/Tokyo" ? "America/New_York" : "Asia/Tokyo"))
        var d = draft()
        let start = d.start
        func clock(_ date: Date, _ zone: TimeZone) -> DateComponents {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone
            return cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        }
        XCTAssertTrue(d.setTimeZone(other))
        XCTAssertEqual(d.timeZone, other)
        XCTAssertEqual(clock(d.start, other), clock(start, home), "3 PM here is 3 PM there")
        XCTAssertNotEqual(d.start, start)
        XCTAssertEqual(d.end.timeIntervalSince(d.start), 3600)
        // And back.
        XCTAssertTrue(d.setTimeZone(home))
        XCTAssertEqual(d.start, start)
        XCTAssertFalse(d.setTimeZone(home), "the same zone moves nothing")

        // An all-day event has no clock time to keep.
        var day = EventDraft(start: start, end: start, isAllDay: true, calendarID: "home")
        XCTAssertFalse(day.setTimeZone(other))
        XCTAssertEqual(day.start, start)
    }
}
