import AlmanacCore
import AppKit

/// Sample calendars for `Almanac -demo YES`: nothing here touches real calendars.
enum DemoData {
    static func make() -> ([CalendarInfo], [CalEvent]) {
        let cals = [
            CalendarInfo(id: "home", title: "Home", account: "iCloud", color: .systemBlue, writable: true),
            CalendarInfo(id: "work", title: "Work", account: "iCloud", color: .systemPurple, writable: true),
            CalendarInfo(id: "family", title: "Family", account: "iCloud", color: .systemGreen, writable: true),
            CalendarInfo(id: "travel", title: "Travel", account: "iCloud", color: .systemOrange, writable: true),
            CalendarInfo(id: "holidays", title: "US Holidays", account: "Other", color: .systemRed, writable: false),
            CalendarInfo(id: "birthdays", title: "Birthdays", account: "Other", color: .systemGray, writable: false),
        ]
        let cal = Calendar.current
        let week = cal.startOfWeek(for: .now)
        var out: [CalEvent] = []
        func add(_ title: String, _ c: String, _ day: Int, _ from: Int, _ to: Int, _ place: String = "") {
            let d = cal.adding(days: day, to: week), info = cals.first { $0.id == c }!
            out.append(CalEvent(id: "demo\(out.count)", title: title, start: cal.date(onDay: d, minute: from),
                                end: cal.date(onDay: d, minute: to), isAllDay: false, calendarID: c,
                                color: info.color, editable: info.writable, location: place))
        }
        func allDay(_ title: String, _ c: String, _ start: Date, _ days: Int = 1, kind: CalEvent.Kind = .standard) {
            let info = cals.first { $0.id == c }!
            out.append(CalEvent(id: "demo\(out.count)", title: title, start: start, end: cal.adding(days: days, to: start),
                                isAllDay: true, calendarID: c, color: info.color, editable: info.writable, kind: kind))
        }
        for w in -5...6 {
            let o = w * 7
            for d in 1...5 { add("Stand-up", "work", o + d, 570, 585) }
            add("Design review", "work", o + 2, 600, 690, "Room 4")
            add("1:1 with Sam", "work", o + 2, 630, 660)
            add("Planning", "work", o + 1, 780, 870)
            add("Yoga", "home", o + 3, 1080, 1140, "Community Center")
            add("Farmers market", "family", o + 6, 540, 630)
            if w % 2 == 0 { add("Dinner with Alex", "home", o + 4, 1110, 1230); add("Dentist", "home", o + 4, 660, 720) }
            if w % 3 == 0 { allDay("Portland trip", "travel", cal.adding(days: o + 4, to: week), 5) }
            if w == 0 { add("Lunch", "home", 2, 720, 780); add("Focus time", "work", 2, 840, 960); add("School play", "family", 2, 1080, 1170) }
        }
        allDay("Sam’s Birthday", "birthdays", cal.adding(days: 3, to: week), kind: .birthday)
        for i in out.indices {
            switch out[i].title {
            case "Planning":
                out[i].guests = .invitedByMe; out[i].attendees = ["Sam", "Alex"]
                out[i].notes = "Agenda in the team folder.\nJoin: https://meet.google.com/abc-defg-hij"
            case "Stand-up": out[i].url = URL(string: "https://zoom.us/j/1234567890")
            case "Design review": out[i].guests = .invitedByOther; out[i].attendees = ["Priya", "Sam"]
            default: break
            }
            out[i].findCall()
        }
        let y = cal.component(.year, from: .now)
        for yy in (y - 1)...(y + 1) {
            for (m, d, t) in [(1, 1, "New Year's Day"), (7, 4, "Independence Day"), (12, 25, "Christmas Day"), (12, 31, "New Year's Eve")] {
                allDay(t, "holidays", cal.date(from: DateComponents(year: yy, month: m, day: d))!, kind: .holiday)
            }
        }
        return (cals, out)
    }
}
