import AlmanacCore
import DockIcon
import EventKit
import Observation
import SwiftUI

enum ViewMode: String, CaseIterable, Identifiable {
    case day = "Day", week = "Week", month = "Month", year = "Year"
    var id: Self { self }
}

@MainActor @Observable
final class AppModel {
    let events: EventStore
    let weather: WeatherStore

    var mode: ViewMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "viewMode")
            if mode == .month { topWeek = Self.topWeek(for: date) }
        }
    }
    /// The selected day. Set through `go(to:)` so the month grid follows.
    private(set) var date: Date
    /// First week row shown in the month view; scrolling moves it a week at a time.
    private(set) var topWeek: Date
    private(set) var now = Date.now

    /// Anchor of the open event popover: event id plus where it was clicked.
    var selection: String?
    var draft: EventDraft?
    /// A change to a repeating event waiting for "only this" or "all future".
    var pendingChange: PendingChange?
    var searchText = ""
    var showsPlacePicker = false

    struct PendingChange {
        let title: String
        var isDelete = false
        var repeats = true
        let apply: (EKSpan) -> Void
    }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var dayObserver: DayObserver?

    init(demo: Bool = UserDefaults.standard.bool(forKey: "demo")) {
        events = EventStore(demo: demo)
        weather = WeatherStore(demo: demo)
        mode = UserDefaults.standard.string(forKey: "viewMode").flatMap(ViewMode.init) ?? .month
        let today = Calendar.current.startOfDay(for: .now)
        date = today
        topWeek = Self.topWeek(for: today)
        loadEvents()
    }

    func start() async {
        guard timer == nil else { return }
        NSApp.applicationIconImage = DockIcon.image()
        dayObserver = DayObserver { NSApp.applicationIconImage = DockIcon.image() }
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        async let w: Void = weather.start()
        await events.start()
        await w
    }

    private func tick() {
        let cal = Calendar.current, new = Date.now
        if !cal.isDate(new, equalTo: now, toGranularity: .minute) {
            // Follow midnight if the user is sitting on today.
            let follow = cal.isDate(date, inSameDayAs: now) && !cal.isDate(new, inSameDayAs: now)
            now = new
            if follow { go(to: new) }
        }
        Task { await weather.refreshIfStale() }
    }

    // MARK: Navigation

    static func topWeek(for date: Date) -> Date {
        let c = Calendar.current
        return c.startOfWeek(for: c.startOfMonth(for: date))
    }

    func go(to d: Date) {
        date = Calendar.current.startOfDay(for: d)
        topWeek = Self.topWeek(for: date)
        dateChanged()
    }

    func step(_ n: Int) {
        let cal = Calendar.current
        selection = nil
        switch mode {
        case .day: go(to: cal.adding(days: n, to: date))
        case .week: go(to: cal.adding(days: 7 * n, to: date))
        case .month: go(to: cal.date(byAdding: .month, value: n, to: cal.startOfMonth(for: date))!)
        case .year: go(to: cal.date(byAdding: .year, value: n, to: date)!)
        }
    }

    func scrollMonth(weeks: Int) {
        let cal = Calendar.current
        topWeek = cal.adding(days: 7 * weeks, to: topWeek)
        // The title names the month filling the middle of the grid.
        let middle = cal.adding(days: 17, to: topWeek)
        if !cal.isDate(middle, equalTo: date, toGranularity: .month) {
            date = cal.startOfMonth(for: middle)
            dateChanged()
        }
    }

    private func dateChanged() {
        loadEvents()
        let year = Calendar.current.component(.year, from: date)
        Task { await weather.ensureHistory(year) }
    }

    private func loadEvents() {
        let cal = Calendar.current
        let unit: Calendar.Component = mode == .year ? .year : .month
        events.load(cal.dateInterval(of: unit, for: date)!)
    }

    func modeChanged() { selection = nil; loadEvents() }

    // MARK: Editing

    func newEvent(on day: Date? = nil) {
        let cal = Calendar.current
        let d = day ?? date
        // The next full hour, on the chosen day.
        let hour = min(cal.component(.hour, from: .now) + 1, 23)
        let start = cal.date(onDay: d, minute: hour * 60)
        newEvent(from: start, to: start.addingTimeInterval(3600))
    }

    func newEvent(from start: Date, to end: Date, allDay: Bool = false) {
        guard let id = events.defaultCalendarID else { return }
        selection = nil
        draft = EventDraft(start: start, end: end, isAllDay: allDay, calendarID: id)
    }

    func save(_ d: EventDraft) {
        guard let e = d.existing, e.repeats else { events.save(d, span: .thisEvent); return }
        pendingChange = PendingChange(title: "“\(e.title)” is a repeating event") { [events] in events.save(d, span: $0) }
    }

    func delete(_ e: CalEvent) {
        selection = nil
        pendingChange = PendingChange(title: "Delete “\(e.title)”?", isDelete: true, repeats: e.repeats) { [events] in events.delete(e, span: $0) }
    }

    func move(_ e: CalEvent, days: Int, startMinutes: Int, endMinutes: Int, undo: UndoManager?) {
        let cal = Calendar.current
        let start = cal.shift(e.start, days: days, minutes: startMinutes)
        let end = cal.shift(e.end, days: days, minutes: endMinutes)
        guard e.editable, end > start, start != e.start || end != e.end else { return }
        if e.repeats {
            pendingChange = PendingChange(title: "“\(e.title)” is a repeating event") { [events] in
                events.move(e, start: start, end: end, span: $0, undo: undo)
            }
        } else {
            events.move(e, start: start, end: end, span: .thisEvent, undo: undo)
        }
    }
}
