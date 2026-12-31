import XCTest
@testable import AlmanacCore

final class DateGridTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        c.firstWeekday = 1
        return c
    }()
    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: day, hour: h, minute: min))!
    }

    func testStartOfWeekRespectsFirstWeekday() {
        XCTAssertEqual(cal.startOfWeek(for: d(2026, 12, 30, 15)), d(2026, 12, 27))
        cal.firstWeekday = 2
        XCTAssertEqual(cal.startOfWeek(for: d(2026, 12, 27)), d(2026, 12, 21))
    }

    func testShiftKeepsWallClockAcrossDST() {
        // US clocks go forward on 14 March 2027.
        XCTAssertEqual(cal.shift(d(2027, 3, 13, 9), days: 1, minutes: 0), d(2027, 3, 14, 9))
        XCTAssertEqual(cal.shift(d(2027, 1, 1, 23, 30), days: 0, minutes: 60), d(2027, 1, 2, 0, 30))
        XCTAssertEqual(cal.shift(d(2027, 1, 2, 0, 15), days: 0, minutes: -30), d(2027, 1, 1, 23, 45))
    }

    func testDayKey() {
        XCTAssertEqual(DayKey("2026-02-03T07:18")?.iso, "2026-02-03")
        XCTAssertNil(DayKey("nope"))
        XCTAssertLessThan(DayKey("2026-12-31")!, DayKey("2027-01-01")!)
        XCTAssertEqual(DayKey("2027-12-31")!.ordinal, 366)
    }

    func testDayKeyRejectsImpossibleDates() {
        for bad in ["2025-13-01", "2025-00-10", "2025-06-99", "2025-06-00"] {
            XCTAssertNil(DayKey(bad), bad)
        }
        XCTAssertNotNil(DayKey("2024-02-29"))
        // A key built directly can still be out of range; it must not crash the table lookup.
        XCTAssertEqual(DayKey(year: 2025, month: 13, day: 40).ordinal, 366)
        XCTAssertEqual(DayKey(year: 2025, month: 0, day: 0).ordinal, 1)
    }
}

final class LayoutTests: XCTestCase {
    typealias C = ColumnLayout.Item
    typealias L = LaneLayout.Item

    func testOverlapsSitSideBySideAndWiden() {
        let r = ColumnLayout.layout([
            C(id: "a", start: 540, end: 660), C(id: "b", start: 540, end: 600),
            C(id: "c", start: 570, end: 600), C(id: "d", start: 610, end: 650),
            C(id: "solo", start: 700, end: 760),
        ])
        XCTAssertEqual(r["a"], .init(column: 0, span: 1, columns: 3))
        XCTAssertEqual(r["b"], .init(column: 1, span: 1, columns: 3))
        XCTAssertEqual(r["c"], .init(column: 2, span: 1, columns: 3))
        XCTAssertEqual(r["d"], .init(column: 1, span: 2, columns: 3))
        XCTAssertEqual(r["solo"], .init(column: 0, span: 1, columns: 1))
    }

    func testBackToBackDoesNotOverlap() {
        let r = ColumnLayout.layout([C(id: "a", start: 540, end: 600), C(id: "b", start: 600, end: 660)])
        XCTAssertEqual(r["a"]?.columns, 1)
        XCTAssertEqual(r["b"]?.columns, 1)
    }

    func testLanesClipToWeek() {
        let r = LaneLayout.layout([L(id: "trip", first: -2, last: 1), L(id: "x", first: 1, last: 1),
                                   L(id: "long", first: 5, last: 9), L(id: "gone", first: 8, last: 9)])
        XCTAssertEqual(r.segments.count, 3)
        XCTAssertEqual(r.segments[0], .init(id: "trip", first: 0, last: 1, lane: 0, continuesBefore: true, continuesAfter: false))
        XCTAssertEqual(r.segments[1].lane, 1)
        XCTAssertTrue(r.segments[2].continuesAfter)
    }

    func testOverflowAccountsForEveryEvent() {
        let items = [L(id: "bar1", first: 0, last: 3), L(id: "bar2", first: 0, last: 1),
                     L(id: "a", first: 0, last: 0), L(id: "b", first: 0, last: 0), L(id: "c", first: 3, last: 3)]
        let r = LaneLayout.layout(items, capacity: 2)
        for col in 0..<7 {
            let shown = r.segments.filter { $0.first <= col && col <= $0.last }.count
            let total = items.filter { $0.first <= col && col <= $0.last }.count
            XCTAssertEqual(shown + r.hidden[col], total, "column \(col)")
            XCTAssertLessThanOrEqual(shown + (r.hidden[col] > 0 ? 1 : 0), 2)
        }
    }
}

final class LinkTests: XCTestCase {
    func testFindsOnlyWebLinks() {
        let text = "Agenda: https://example.com/doc?id=1, see also example.org/notes. Call ssh://host.example or mailto:a@b.co, file:///etc/passwd"
        let found = EventLinks.webLinks(in: text).map(\.url)
        XCTAssertEqual(found.first?.absoluteString, "https://example.com/doc?id=1")
        // A bare domain is given http or https depending on the macOS version.
        XCTAssertEqual(found.map { ($0.host ?? "") + $0.path }, ["example.com/doc", "example.org/notes"])
        XCTAssertTrue(found.allSatisfy { ["http", "https"].contains($0.scheme) })
        XCTAssertTrue(EventLinks.webLinks(in: "No links here").isEmpty)
        XCTAssertTrue(EventLinks.webLinks(in: "").isEmpty)
    }

    func testLinkedKeepsTheTextAndMarksTheLinks() {
        let text = "Café ☕️ notes: https://example.com/a and more"
        let a = EventLinks.linked(text)
        XCTAssertEqual(String(a.characters), text)
        let runs = a.runs.compactMap { r in r.link.map { (String(a[r.range].characters), $0.absoluteString) } }
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs.first?.0, "https://example.com/a")
        XCTAssertEqual(runs.first?.1, "https://example.com/a")
    }

    func testFindsTheMeetingLink() throws {
        let zoom = """
        Sam is inviting you to a scheduled Zoom meeting.
        Join Zoom Meeting
        https://us02web.zoom.us/j/81234567890?pwd=abcDEF123
        Find your local number: https://us02web.zoom.us/u/kabcdefg
        """
        let m = try XCTUnwrap(EventLinks.meeting(url: nil, location: "", notes: zoom))
        XCTAssertEqual(m.service, "Zoom")
        XCTAssertEqual(m.url.absoluteString, "https://us02web.zoom.us/j/81234567890?pwd=abcDEF123")

        // Location beats notes; the event's own URL beats both.
        let inLocation = EventLinks.meeting(url: nil, location: "Room 4 / https://meet.google.com/abc-defg-hij", notes: zoom)
        XCTAssertEqual(inLocation?.service, "Google Meet")
        let inURL = EventLinks.meeting(url: URL(string: "https://teams.microsoft.com/l/meetup-join/19%3ameeting_x/0"),
                                       location: "https://meet.google.com/abc-defg-hij", notes: zoom)
        XCTAssertEqual(inURL?.service, "Microsoft Teams")

        for (link, service) in [("https://acme.webex.com/meet/sam", "Webex"), ("https://facetime.apple.com/join#v=1&p=x", "FaceTime"),
                                ("https://zoom.us/my/sam", "Zoom"), ("https://teams.live.com/meet/9312345", "Microsoft Teams")] {
            XCTAssertEqual(EventLinks.meeting(url: nil, location: link, notes: "")?.service, service, link)
        }
    }

    func testIgnoresLookalikesAndOrdinaryLinks() {
        for link in ["https://zoom.us.example.com/j/123", "https://notzoom.us/j/123", "https://example.com/zoom.us/j/123",
                     "https://zoom.us/u/kabcdefg", "https://zoom.us/", "https://teams.microsoft.com/meetingOptions/?x=1",
                     "https://meet.google.com", "https://example.com/agenda", "zoommtg://zoom.us/join?confno=123"] {
            XCTAssertNil(EventLinks.meeting(url: URL(string: link), location: link, notes: link), link)
        }
        XCTAssertNil(EventLinks.meeting(url: nil, location: "Conference room B", notes: "Bring snacks."))
    }
}

final class SwipeTests: XCTestCase {
    /// Feeds one gesture: began, the given movements, ended. Returns every step it produced.
    private func swipe(_ t: inout SwipeTracker, _ moves: [(Double, Double)], at time: TimeInterval = 0) -> [Int] {
        var out = [t.feed(dx: 0, dy: 0, phase: .began, time: time)]
        for (i, m) in moves.enumerated() {
            out.append(t.feed(dx: m.0, dy: m.1, phase: .changed, time: time + Double(i) * 0.01))
        }
        out.append(t.feed(dx: 0, dy: 0, phase: .ended, time: time + 1))
        return out.filter { $0 != 0 }
    }

    func testOneSwipeIsOneStepInTheRightDirection() {
        var t = SwipeTracker()
        // Content moving left shows what comes next.
        XCTAssertEqual(swipe(&t, Array(repeating: (-20, 0), count: 30)), [1])
        XCTAssertEqual(swipe(&t, Array(repeating: (20, 1), count: 30)), [-1])
    }

    func testShortOrVerticalMovementDoesNothing() {
        var t = SwipeTracker()
        XCTAssertEqual(swipe(&t, [(-20, 0), (-20, 0)]), [])
        XCTAssertEqual(swipe(&t, Array(repeating: (-3, -30), count: 40)), [])
        // Diagonal: not clearly sideways.
        XCTAssertEqual(swipe(&t, Array(repeating: (-20, 15), count: 20)), [])
    }

    func testMomentumAfterLiftingDoesNotStepAgain() {
        var t = SwipeTracker()
        XCTAssertEqual(swipe(&t, Array(repeating: (-30, 0), count: 5)), [1])
        for i in 0..<50 {
            XCTAssertEqual(t.feed(dx: -40, dy: 0, phase: .momentum, time: 2 + Double(i) * 0.01), 0)
        }
        // The next real swipe works straight away.
        XCTAssertEqual(swipe(&t, Array(repeating: (-30, 0), count: 5), at: 3), [1])
    }

    func testWheelWithoutGesturesStepsOncePerBurst() {
        var t = SwipeTracker()
        let first = (0..<10).map { t.feed(dx: -20, dy: 0, phase: .none, time: Double($0) * 0.05) }
        XCTAssertEqual(first.filter { $0 != 0 }, [1])
        let second = (0..<10).map { t.feed(dx: 20, dy: 0, phase: .none, time: 5 + Double($0) * 0.05) }
        XCTAssertEqual(second.filter { $0 != 0 }, [-1])
    }
}

final class EventOptionsTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "en_US")
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }

    func testRepeatSummaries() {
        XCTAssertEqual(RepeatRule(unit: .day).summary(calendar: cal), "Every day")
        XCTAssertEqual(RepeatRule(unit: .week, every: 2, weekdays: [4, 2], end: .after(10)).summary(calendar: cal),
                       "Every 2 weeks on Mon, Wed, 10 times")
        XCTAssertEqual(RepeatRule(unit: .year, end: .after(1)).summary(calendar: cal), "Every year, once")
        XCTAssertEqual(RepeatRule(unit: .month, every: 3, end: .on(Date(timeIntervalSince1970: 1_800_000_000))).summary(calendar: cal),
                       "Every 3 months, until Jan 15, 2027")
        // Weekdays only mean something for weekly repeats, and run in the calendar's order.
        XCTAssertEqual(RepeatRule(unit: .month, weekdays: [2]).summary(calendar: cal), "Every month")
        var monday = cal
        monday.firstWeekday = 2
        XCTAssertEqual(RepeatRule(unit: .week, weekdays: [1, 2]).summary(calendar: monday), "Every week on Mon, Sun")
    }

    func testAlertLabels() {
        XCTAssertEqual(AlertOffset.label(900, allDay: false), "15 minutes before")
        XCTAssertEqual(AlertOffset.label(0, allDay: false), "At time of event")
        XCTAssertEqual(AlertOffset.label(2700, allDay: false), "45 minutes before")
        XCTAssertEqual(AlertOffset.label(5400, allDay: false), "90 minutes before")
        XCTAssertEqual(AlertOffset.label(3 * 3600, allDay: false), "3 hours before")
        XCTAssertEqual(AlertOffset.label(-1800, allDay: false), "30 minutes after")
        XCTAssertEqual(AlertOffset.label(60, allDay: false), "1 minute before")
        // An all-day event starts at midnight: its alerts say when in the day.
        XCTAssertEqual(AlertOffset.label(-9 * 3600, allDay: true), "On day of event (9 AM)")
        XCTAssertEqual(AlertOffset.label(15 * 3600, allDay: true), "1 day before (9 AM)")
        XCTAssertEqual(AlertOffset.label(0, allDay: true), "At start of event")
        XCTAssertTrue(AlertOffset.isPreset(900, allDay: false))
        XCTAssertFalse(AlertOffset.isPreset(900, allDay: true))
        for allDay in [false, true] {
            let all = AlertOffset.presets(allDay: allDay)
            XCTAssertEqual(Set(all.map(\.before)).count, all.count)
            XCTAssertEqual(Set(all.map(\.label)).count, all.count)
        }
    }

    func testAlertAmounts() {
        XCTAssertEqual(AlertOffset.split(2700).count, 45)
        XCTAssertEqual(AlertOffset.split(2700).unit, .minutes)
        XCTAssertEqual(AlertOffset.split(7200).count, 2)
        XCTAssertEqual(AlertOffset.split(7200).unit, .hours)
        XCTAssertEqual(AlertOffset.split(-172_800).count, 2)
        XCTAssertEqual(AlertOffset.split(-172_800).unit, .days)
        XCTAssertEqual(AlertOffset.split(0).unit, .minutes)
        XCTAssertEqual(AlertOffset.join(45, .minutes), 2700)
        XCTAssertEqual(AlertOffset.join(2, .days), 172_800)
        XCTAssertEqual(AlertOffset.join(-3, .hours), 0)
    }

    func testTimeZoneList() throws {
        let regions = ZoneList.regions(["Europe/Paris", "America/New_York", "UTC", "America/Argentina/Buenos_Aires", "Europe/London"])
        XCTAssertEqual(regions.map(\.name), ["America", "Europe", "Other"])
        XCTAssertEqual(regions[0].zones.map(\.place), ["Buenos Aires", "New York"])
        XCTAssertEqual(regions[1].zones.map(\.id), ["Europe/London", "Europe/Paris"])
        XCTAssertFalse(ZoneList.regions().isEmpty)

        let la = TimeZone(identifier: "America/Los_Angeles")!, sydney = TimeZone(identifier: "Australia/Sydney")!
        let f = ISO8601DateFormatter()
        f.timeZone = sydney
        let d = try XCTUnwrap(f.date(from: "2026-12-31T15:00:00-08:00"))
        XCTAssertEqual(f.string(from: ZoneList.keepingClock(d, from: la, to: sydney)), "2026-12-31T15:00:00+11:00")
        XCTAssertEqual(ZoneList.keepingClock(ZoneList.keepingClock(d, from: la, to: sydney), from: sydney, to: la), d)
        XCTAssertEqual(ZoneList.keepingClock(d, from: la, to: la), d)
    }
}

final class PageSlideTests: XCTestCase {
    func testGlideIsDroppedForReduceMotion() {
        XCTAssertEqual(PageSlide.glide(steps: 1, reduceMotion: false), 0.2)
        XCTAssertEqual(PageSlide.glide(steps: 0, reduceMotion: false), 0.2, "back to where it was")
        XCTAssertEqual(PageSlide.glide(steps: -7, reduceMotion: false), 0.3)
        for steps in [-7, -1, 0, 1, 7] { XCTAssertEqual(PageSlide.glide(steps: steps, reduceMotion: true), 0) }
    }

    /// Feeds one gesture and returns everything it produced.
    /// Events arrive `rate` times a second.
    private func gesture(_ p: inout PageSlide, _ moves: [(Double, Double)], unit: Double, limit: Double,
                         rate: Double = 60) -> [PageSlide.Outcome] {
        var t = 100.0
        var out = [p.feed(dx: 0, dy: 0, phase: .began, time: t, unit: unit, limit: limit)]
        for m in moves {
            t += 1 / rate
            out.append(p.feed(dx: m.0, dy: m.1, phase: .changed, time: t, unit: unit, limit: limit))
        }
        out.append(p.feed(dx: 0, dy: 0, phase: .ended, time: t + 1 / rate, unit: unit, limit: limit))
        return out
    }
    /// The Day view: one step is the whole width.
    private func page(_ p: inout PageSlide, _ moves: [(Double, Double)]) -> [PageSlide.Outcome] {
        gesture(&p, moves, unit: 700, limit: 700)
    }
    /// The Week view: one step is a day, and a swipe can cross up to seven.
    private func days(_ p: inout PageSlide, _ moves: [(Double, Double)]) -> [PageSlide.Outcome] {
        gesture(&p, moves, unit: 100, limit: 700)
    }
    /// A drag that ends with the fingers at rest, so nothing carries on.
    private func slow(_ dx: Double, _ count: Int) -> [(Double, Double)] {
        Array(repeating: (dx, 0), count: count) + Array(repeating: (dx < 0 ? -0.2 : 0.2, 0), count: 15)
    }

    private func slides(_ o: [PageSlide.Outcome]) -> [Double] {
        o.compactMap { if case .slide(let v) = $0 { v } else { nil } }
    }

    func testDaysFollowTheFingers() {
        var p = PageSlide()
        let out = page(&p, Array(repeating: (-10, 0.5), count: 30))
        let s = slides(out)
        // Every event moves the days a little further, with no jumps.
        XCTAssertEqual(s.count, 30)
        XCTAssertEqual(s.first, -10)
        XCTAssertEqual(s.last, -300)
        XCTAssertTrue(zip(s, s.dropFirst()).allSatisfy { $1 - $0 == -10 })
        XCTAssertEqual(out.last, .settle(steps: 1))
    }

    func testSlowSwipeInTheWeekViewGoesDayByDay() {
        var p = PageSlide()
        // It rests on the day nearest to where the fingers left it.
        XCTAssertEqual(days(&p, slow(-10, 10)).last, .settle(steps: 1))
        XCTAssertEqual(days(&p, slow(-10, 21)).last, .settle(steps: 2))
        XCTAssertEqual(days(&p, slow(-10, 24)).last, .settle(steps: 2))
        XCTAssertEqual(days(&p, slow(-10, 26)).last, .settle(steps: 3))
        XCTAssertEqual(days(&p, slow(10, 10)).last, .settle(steps: -1))
        XCTAssertEqual(days(&p, slow(10, 48)).last, .settle(steps: -5))
        // A small nudge goes back.
        XCTAssertEqual(days(&p, slow(-10, 2)).last, .settle(steps: 0))
        // A brisk one that didn't get half a day across still moves a day, but only a day.
        XCTAssertEqual(days(&p, Array(repeating: (-6, 0), count: 5)).last, .settle(steps: 1))
        // Fast at first but slowed to a stop before lifting: it is where the fingers are that counts.
        XCTAssertEqual(days(&p, Array(repeating: (-30, 0), count: 5) + slow(-1, 3)).last, .settle(steps: 2))
    }

    func testQuickSwipeInTheWeekViewGoesExactlyAWeek() {
        var p = PageSlide()
        // Whether the fingers travelled one column or four.
        XCTAssertEqual(days(&p, Array(repeating: (-30, 0), count: 4)).last, .settle(steps: 7))
        XCTAssertEqual(days(&p, Array(repeating: (-40, 0), count: 10)).last, .settle(steps: 7))
        XCTAssertEqual(days(&p, Array(repeating: (35, 0), count: 6)).last, .settle(steps: -7))
        // The days never slide further than the week drawn either side.
        let hard = days(&p, Array(repeating: (-90, 0), count: 30))
        XCTAssertEqual(slides(hard).min(), -700)
        XCTAssertEqual(hard.last, .settle(steps: 7))
        // The same finger speed reported twice as often, in half-sized pieces, is just as quick.
        XCTAssertEqual(gesture(&p, Array(repeating: (-15, 0), count: 8), unit: 100, limit: 700, rate: 120).last, .settle(steps: 7))
        // And the same sized pieces arriving at half the rate are a slower swipe: day by day.
        XCTAssertEqual(gesture(&p, Array(repeating: (-15, 0), count: 8), unit: 100, limit: 700, rate: 30).last, .settle(steps: 1))
        // Thrown one way, then flicked back: it has not gone anywhere.
        XCTAssertEqual(days(&p, Array(repeating: (-10, 0), count: 6) + Array(repeating: (20, 0), count: 2)).last, .settle(steps: 0))
    }

    func testDayViewTurnsOnePage() {
        var p = PageSlide()
        // A slow drag that stops short goes back.
        XCTAssertEqual(page(&p, slow(-10, 10)).last, .settle(steps: 0))
        // Past a third of the page, to the right: the previous day.
        XCTAssertEqual(page(&p, slow(10, 30)).last, .settle(steps: -1))
        // A short, quick flick.
        XCTAssertEqual(page(&p, Array(repeating: (-25, 0), count: 4)).last, .settle(steps: 1))
        // Dragged out and brought most of the way back.
        XCTAssertEqual(page(&p, Array(repeating: (-10, 0), count: 30) + Array(repeating: (10, 0), count: 25)).last, .settle(steps: 0))
        // However hard the swipe, one page.
        let hard = page(&p, Array(repeating: (-80, 0), count: 30))
        XCTAssertEqual(slides(hard).min(), -700)
        XCTAssertEqual(hard.last, .settle(steps: 1))
    }

    func testVerticalScrollingIsLeftAlone() {
        var p = PageSlide()
        // Mostly vertical, even if it drifts sideways later on.
        let out = days(&p, Array(repeating: (1, -12), count: 10) + Array(repeating: (-20, -2), count: 20))
        XCTAssertTrue(out.allSatisfy { $0 == .ignore })
        // Its glide afterwards scrolls as normal.
        XCTAssertEqual(p.feed(dx: 0, dy: -30, phase: .momentum, time: 200, unit: 100, limit: 700), .ignore)
    }

    func testGlideAfterASidewaysSwipeIsSwallowed() {
        var p = PageSlide()
        _ = days(&p, Array(repeating: (-25, 0), count: 4))
        XCTAssertEqual(p.feed(dx: -30, dy: -3, phase: .momentum, time: 200, unit: 100, limit: 700), .consume)
        // A device without gestures is not this type's business.
        XCTAssertEqual(p.feed(dx: -30, dy: 0, phase: .none, time: 200, unit: 100, limit: 700), .ignore)
    }
}

final class WeatherTests: XCTestCase {
    func testParseSkipsNullsAndMarksSource() throws {
        let json = """
        {"daily":{"time":["2026-12-26","2026-12-27","2026-12-28"],"weather_code":[3,63,null],
        "temperature_2m_max":[7.5,8.3,null],"temperature_2m_min":[-0.3,0.7,null],
        "precipitation_probability_max":[0,80,20],"sunrise":["2026-12-26T07:18","2026-12-27T07:18","2026-12-28T07:19"],
        "sunset":["2026-12-26T16:34","2026-12-27T16:35","2026-12-28T16:36"]},
        "hourly":{"time":["2026-12-27T00:00","2026-12-27T01:00"],"temperature_2m":[1.0,null],
        "weather_code":[0,0],"precipitation_probability":[5,5],"is_day":[0,0]}}
        """
        let p = try OpenMeteo.parse(Data(json.utf8), today: DayKey("2026-12-27")!)
        XCTAssertEqual(p.days.count, 2)
        XCTAssertEqual(p.days[DayKey("2026-12-26")!]?.source, .observed)
        XCTAssertNil(p.days[DayKey("2026-12-26")!]?.precipitationChance)
        let today = try XCTUnwrap(p.days[DayKey("2026-12-27")!])
        XCTAssertEqual(today.source, .forecast)
        XCTAssertEqual(today.condition, .rain)
        XCTAssertEqual(today.precipitationChance, 80)
        XCTAssertEqual(today.sunset, "16:35")
        XCTAssertEqual(p.hours[DayKey("2026-12-27")!]?.count, 1)
        XCTAssertEqual(p.hours[DayKey("2026-12-27")!]?.first?.isDay, false)
    }

    func testArchiveResponseWithoutOptionalFields() throws {
        let json = #"{"daily":{"time":["2020-02-29"],"weather_code":[75],"temperature_2m_max":[1],"temperature_2m_min":[-4]}}"#
        let p = try OpenMeteo.parse(Data(json.utf8), today: DayKey("2026-12-27")!)
        XCTAssertEqual(p.days[DayKey("2020-02-29")!]?.condition, .snow)
    }

    func testBadDatesInAReplyAreSkipped() throws {
        let json = #"{"daily":{"time":["2025-13-01","2025-06-15"],"weather_code":[3,3],"temperature_2m_max":[9,9],"temperature_2m_min":[1,1]}}"#
        let p = try OpenMeteo.parse(Data(json.utf8), today: DayKey("2026-12-27")!)
        XCTAssertEqual(Array(p.days.keys), [DayKey("2025-06-15")!])
        _ = Climatology(history: p.days)
    }

    func testClimatologyAveragesAcrossYearEnd() {
        var h: [DayKey: DayWeather] = [:]
        for y in 2021...2025 {
            for d in 25...31 { h[DayKey(year: y, month: 12, day: d)] = .init(condition: .rain, high: 10, low: 0, source: .observed) }
            for d in 1...7 { h[DayKey(year: y, month: 1, day: d)] = .init(condition: .clear, high: 20, low: 10, source: .observed) }
        }
        let c = Climatology(history: h)
        let nye = c.typical(for: DayKey("2027-12-31")!)!
        XCTAssertEqual(nye.source, .typical)
        XCTAssertGreaterThan(nye.high, 10); XCTAssertLessThan(nye.high, 20)
        XCTAssertEqual(nye.condition, .rain)
        XCTAssertNil(c.typical(for: DayKey("2027-07-01")!))
    }

    func testParsesTheFurtherDetailWhenItIsThere() throws {
        let json = """
        {"daily":{"time":["2026-12-30","2026-12-31"],"weather_code":[65,61],
        "temperature_2m_max":[14.3,13.3],"temperature_2m_min":[10.1,8.3],
        "apparent_temperature_max":[12.2,null],"apparent_temperature_min":[7.2,6.3],
        "wind_speed_10m_max":[34.9,15.8],"uv_index_max":[0.95,6.4],"precipitation_sum":[26.2,0.0]}}
        """
        let p = try OpenMeteo.parse(Data(json.utf8), today: DayKey("2026-12-31")!)
        let a = try XCTUnwrap(p.days[DayKey("2026-12-30")!]), b = try XCTUnwrap(p.days[DayKey("2026-12-31")!])
        XCTAssertEqual(a.feelsHigh, 12.2); XCTAssertEqual(a.feelsLow, 7.2)
        XCTAssertEqual(a.windMax, 34.9); XCTAssertEqual(a.uvIndex, 0.95); XCTAssertEqual(a.precipitation, 26.2)
        XCTAssertNil(b.feelsHigh, "a null in the reply is no value, not a failure")
        XCTAssertEqual(b.feelsLow, 6.3)
        // A reply without these fields (the archive, or a cache from before) still parses.
        let old = #"{"daily":{"time":["2020-02-29"],"weather_code":[75],"temperature_2m_max":[1],"temperature_2m_min":[-4]}}"#
        let o = try XCTUnwrap(OpenMeteo.parse(Data(old.utf8), today: DayKey("2026-12-31")!).days[DayKey("2020-02-29")!])
        XCTAssertNil(o.windMax); XCTAssertNil(o.uvIndex); XCTAssertNil(o.precipitation)
    }

    func testDetailFormatsFollowTheTemperatureUnit() {
        XCTAssertEqual(TemperatureUnit.celsius.wind(34.9), "35 km/h")
        XCTAssertEqual(TemperatureUnit.fahrenheit.wind(34.9), "22 mph")
        XCTAssertEqual(TemperatureUnit.celsius.amount(3.04), "3.0 mm")
        XCTAssertEqual(TemperatureUnit.celsius.amount(26.2), "26 mm")
        XCTAssertEqual(TemperatureUnit.fahrenheit.amount(26.2), "1.03 in")
        XCTAssertEqual([0.95, 2.4, 2.6, 5.4, 7, 9.8, 11].map(DayWeather.uvLabel),
                       ["Low", "Low", "Moderate", "Moderate", "High", "Very high", "Extreme"])
    }

    func testRetryDelayGrowsThenLevelsOff() {
        XCTAssertEqual(RetryDelay.seconds(afterFailures: 0), 0)
        XCTAssertEqual((1...7).map { RetryDelay.seconds(afterFailures: $0) }, [60, 120, 300, 900, 1800, 1800, 1800])
        XCTAssertEqual(RetryDelay.seconds(afterFailures: -1), 0)
    }

    func testUnits() {
        XCTAssertEqual(TemperatureUnit.fahrenheit.format(0), "32°")
        XCTAssertEqual(TemperatureUnit.celsius.format(-0.3), "0°")
    }
}
