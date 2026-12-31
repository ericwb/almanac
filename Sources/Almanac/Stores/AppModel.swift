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
    /// First day shown in the week view. Usually the start of the selected day's week,
    /// but swiping moves it a day at a time, so it can be any day.
    private(set) var weekStart: Date
    private(set) var now = Date.now

    /// Anchor of the open event popover: event id plus where it was clicked.
    var selection: String?
    /// Id of the event picked out by a click. A double click opens its details.
    var highlighted: String?
    /// Goes up each time a key moves the selection, for the view to bring it into sight.
    private(set) var revealed = 0
    /// Where each event on screen is drawn, by event id: the place its details open
    /// beside. An event drawn in several places has the one last clicked or drawn.
    @ObservationIgnored var anchors: [String: String] = [:]
    var draft: EventDraft?
    /// The event that Copy or Cut took, ready to paste as a new one. It is on the system clipboard as
    /// text as well, and once something else is copied there, in this app or any
    /// other, it is no longer what Paste would be expected to bring back.
    var clipboard: EventDraft? { copiedCount == pasteboard.changeCount ? copied : nil }
    private var copied: EventDraft?
    @ObservationIgnored private var copiedCount = -1
    /// The system clipboard, unless a test supplies one of its own.
    @ObservationIgnored let pasteboard: NSPasteboard
    /// A change to a repeating event waiting for "only this" or "all future".
    var pendingChange: PendingChange?
    var searchText = ""
    var isSearching = false
    var showsPlacePicker = false

    struct PendingChange {
        let title: String
        var message: String?
        var isDelete = false
        var repeats = true
        let apply: (EKSpan) -> Void
    }

    /// The window's undo manager, which Edit > Undo works on. The window hands it over.
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var finishedDraft: EventDraft?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var dayObserver: DayObserver?
    @ObservationIgnored private var keyMonitor: Any?

    init(demo: Bool = UserDefaults.standard.bool(forKey: "demo"), pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        events = EventStore(demo: demo)
        weather = WeatherStore(demo: demo)
        mode = UserDefaults.standard.string(forKey: "viewMode").flatMap(ViewMode.init) ?? .month
        let today = Calendar.current.startOfDay(for: .now)
        date = today
        topWeek = Self.topWeek(for: today)
        weekStart = Calendar.current.startOfWeek(for: today)
        loadEvents()
    }

    func start() async {
        guard timer == nil else { return }
        NSApp.applicationIconImage = DockIcon.image()
        dayObserver = DayObserver { NSApp.applicationIconImage = DockIcon.image() }
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, let key = EventKey(e), self.keysGoToEvents(in: e.window), self.perform(key) else { return e }
                return nil
            }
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
        weekStart = Calendar.current.startOfWeek(for: date)
        dateChanged()
    }

    func step(_ n: Int) {
        let cal = Calendar.current
        selection = nil
        highlighted = nil
        switch mode {
        case .day: go(to: cal.adding(days: n, to: date))
        case .week: scrollWeek(days: 7 * n)
        case .month: go(to: cal.date(byAdding: .month, value: n, to: cal.startOfMonth(for: date))!)
        case .year: go(to: cal.date(byAdding: .year, value: n, to: date)!)
        }
    }

    /// Moves the week view by days, keeping the selected day in the same column. The
    /// seven days shown need not be a calendar week afterwards; Today lines them up again.
    func scrollWeek(days n: Int) {
        guard n != 0 else { return }
        let cal = Calendar.current
        selection = nil
        highlighted = nil
        weekStart = cal.adding(days: n, to: weekStart)
        date = cal.adding(days: n, to: date)
        topWeek = Self.topWeek(for: date)
        dateChanged()
    }

    /// A sideways swipe over the hour grid: by days in the Week view, as in Calendar.
    func swipe(days n: Int) {
        if mode == .week { scrollWeek(days: n) } else { step(n) }
    }

    func scrollMonth(weeks: Int) {
        let cal = Calendar.current
        topWeek = cal.adding(days: 7 * weeks, to: topWeek)
        // The title names the month filling the middle of the grid.
        let middle = cal.adding(days: 17, to: topWeek)
        if !cal.isDate(middle, equalTo: date, toGranularity: .month) {
            date = cal.startOfMonth(for: middle)
            weekStart = cal.startOfWeek(for: date)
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

    func modeChanged() { selection = nil; highlighted = nil; loadEvents() }

    func startSearch() { isSearching = true }

    func endSearch() {
        searchText = ""
        isSearching = false
    }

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

    /// The editor hands over its draft here and closes. Saving waits for the sheet to be
    /// gone, because a confirmation can't appear on top of a sheet that is closing.
    func finish(_ d: EventDraft) {
        finishedDraft = d
        draft = nil
    }

    func editorClosed() {
        guard let d = finishedDraft else { return }
        finishedDraft = nil
        save(d)
    }

    /// `name` is what Edit > Undo calls it, if not "New Event" or "Edit Event".
    func save(_ d: EventDraft, name: String? = nil) {
        guard let e = d.existing else { events.save(d, span: .thisEvent, undo: undoManager, name: name); return }
        change(e) { [events, weak self] in events.save(d, span: $0, undo: self?.undoManager, name: name) }
    }

    /// An ordinary event goes at once, as in Calendar: Edit > Undo brings it back.
    /// The question is still asked where there is something to choose or to warn
    /// about (a repeating event, an event with guests), and whenever the delete
    /// couldn't be undone.
    func delete(_ e: CalEvent) {
        selection = nil
        if highlighted == e.id { highlighted = nil }
        if !e.repeats, e.guests == .none, let undoManager {
            events.delete(e, span: .thisEvent, undo: undoManager)
            return
        }
        let warning: String? = switch e.guests {
        case .none: nil
        case .invitedByMe: "Other people are invited. They may be told it’s cancelled."
        case .invitedByOther: "You were invited to this event. Deleting it may decline the invitation."
        }
        pendingChange = PendingChange(title: "Delete “\(e.title)”?", message: warning, isDelete: true, repeats: e.repeats) { [events, weak self] in
            events.delete(e, span: $0, undo: self?.undoManager)
        }
    }

    func move(_ e: CalEvent, days: Int, startMinutes: Int, endMinutes: Int, undo: UndoManager?) {
        let cal = Calendar.current
        let start = cal.shift(e.start, days: days, minutes: startMinutes)
        let end = cal.shift(e.end, days: days, minutes: endMinutes)
        guard e.editable, end > start, start != e.start || end != e.end else { return }
        change(e) { [events] in events.move(e, start: start, end: end, span: $0, undo: undo) }
    }

    // MARK: Event menu

    /// Moves an event to another calendar.
    func move(_ e: CalEvent, toCalendar id: String) {
        guard e.editable, id != e.calendarID, events.writableCalendars.contains(where: { $0.id == id }) else { return }
        var d = EventDraft(e)
        d.calendarID = id
        save(d, name: "Change Calendar")
    }

    /// Keeps the event for Paste, and puts it on the system clipboard as text, so it
    /// can be pasted into a message or a note.
    func copy(_ e: CalEvent) {
        copied = EventDraft.copy(of: e)
        pasteboard.clearContents()
        pasteboard.setString(e.text(), forType: .string)
        copiedCount = pasteboard.changeCount
    }

    /// Copies the event, then deletes it (asking first where a delete would).
    func cut(_ e: CalEvent) {
        guard e.editable else { return }
        copy(e)
        delete(e)
    }

    /// Adds the copied event as a new one on `day`, at its original time of day.
    func paste(on day: Date) {
        guard let c = clipboard, var d = creatable(c) else { return }
        let cal = Calendar.current
        let days = cal.days(from: cal.startOfDay(for: d.start), to: cal.startOfDay(for: day))
        d.start = cal.shift(d.start, days: days, minutes: 0)
        d.end = cal.shift(d.end, days: days, minutes: 0)
        save(d, name: "Paste Event")
    }

    /// Adds a copy of the event at the same time.
    func duplicate(_ e: CalEvent) {
        guard let d = creatable(EventDraft.copy(of: e)) else { return }
        save(d, name: "Duplicate Event")
    }

    /// A copy can come from a calendar that can't be written to (holidays, birthdays):
    /// the new event then goes in the default calendar. Nil if there is nowhere to put it.
    private func creatable(_ draft: EventDraft) -> EventDraft? {
        var d = draft
        if !events.writableCalendars.contains(where: { $0.id == d.calendarID }) {
            guard let id = events.defaultCalendarID else { return nil }
            d.calendarID = id
        }
        return d
    }

    // MARK: Keyboard

    /// The keys that act on the selected event.
    enum EventKey: Equatable {
        case cut, copy, paste, duplicate, delete
        /// Open the editor, show the details, drop the selection.
        case edit, info, deselect
        /// To the event after or before this one in time. The arrows can start from
        /// nothing selected; Tab only moves a selection that is there, so that it is
        /// left alone for moving between controls otherwise.
        case next, previous, tabNext, tabPrevious
        /// To the event nearest in time of day on the day before or after.
        case earlierDay, laterDay

        /// ⌘X, ⌘C, ⌘V, ⌘D, ⌘E, ⌘I, and on their own: Delete or Forward Delete, Return,
        /// Escape, the arrows, and Tab with or without Shift.
        init?(_ e: NSEvent) {
            let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
            self.init(command: flags == .command, plain: flags.isEmpty, shift: flags == .shift,
                      character: e.charactersIgnoringModifiers?.lowercased() ?? "", keyCode: e.keyCode)
        }

        init?(command: Bool, plain: Bool, shift: Bool = false, character: String, keyCode: UInt16) {
            switch (command, plain, character, keyCode) {
            case (true, _, "x", _): self = .cut
            case (true, _, "c", _): self = .copy
            case (true, _, "v", _): self = .paste
            case (true, _, "d", _): self = .duplicate
            case (true, _, "e", _): self = .edit
            case (true, _, "i", _): self = .info
            case (_, true, _, 51), (_, true, _, 117): self = .delete
            case (_, true, _, 36), (_, true, _, 76): self = .edit
            case (_, true, _, 53): self = .deselect
            case (_, true, _, 125): self = .next
            case (_, true, _, 126): self = .previous
            case (_, true, _, 123): self = .earlierDay
            case (_, true, _, 124): self = .laterDay
            case (_, true, _, 48): self = .tabNext
            case (_, _, _, 48) where shift: self = .tabPrevious
            default: return nil
            }
        }
    }

    /// Whether a key press in `window` is meant for the calendar: not while text is being
    /// edited (where the same keys cut, copy and paste text), and not behind a sheet or dialog.
    func keysGoToEvents(in window: NSWindow?) -> Bool {
        guard let window, window === NSApp.mainWindow, window.attachedSheet == nil,
              draft == nil, pendingChange == nil else { return false }
        return !(window.firstResponder is NSText)
    }

    /// The event that is selected, if it is still there.
    var highlightedEvent: CalEvent? {
        highlighted.flatMap { id in events.events.first { $0.id == id } }
    }

    /// Whether there is anything for the key to do: this is also what enables the
    /// Edit menu's items.
    func can(_ key: EventKey) -> Bool {
        switch key {
        case .paste: clipboard != nil
        case .copy, .duplicate: highlightedEvent != nil
        case .cut, .delete, .edit: highlightedEvent?.editable == true
        // The details open beside the event, so it has to be somewhere on screen.
        case .info: highlightedEvent.map { anchors[$0.id] != nil } ?? false
        case .deselect: highlighted != nil
        case .next, .previous: !selectable.isEmpty
        case .tabNext, .tabPrevious, .earlierDay, .laterDay: highlightedEvent != nil && !selectable.isEmpty
        }
    }

    /// The days on show. The year view shows no events.
    var visibleDays: DateInterval? {
        let cal = Calendar.current
        switch mode {
        case .day: return DateInterval(start: date, end: cal.adding(days: 1, to: date))
        case .week: return DateInterval(start: weekStart, end: cal.adding(days: 7, to: weekStart))
        case .month: return DateInterval(start: topWeek, end: cal.adding(days: 7 * MonthView.rows, to: topWeek))
        case .year: return nil
        }
    }

    /// The events on show, in the order they happen: what the keys move between.
    var selectable: [CalEvent] {
        guard let days = visibleDays else { return [] }
        return events.visibleEvents.filter { $0.start < days.end && $0.end > days.start }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private func select(_ e: CalEvent) {
        selection = nil
        highlighted = e.id
        revealed += 1
    }

    /// Moves the selection. False if there is nowhere to go sideways, which lets the
    /// arrow turn the page as it does with nothing selected.
    private func moveSelection(_ key: EventKey) -> Bool {
        let all = selectable, cal = Calendar.current
        guard let current = highlightedEvent, let i = all.firstIndex(where: { $0.id == current.id }) else {
            guard key == .next || key == .previous, !all.isEmpty else { return false }
            // Start with what's coming up, if anything on show still is.
            select(all.first { $0.end >= now } ?? (key == .next ? all[0] : all[all.count - 1]))
            return true
        }
        switch key {
        case .next, .tabNext:
            if i + 1 < all.count { select(all[i + 1]) }
        case .previous, .tabPrevious:
            if i > 0 { select(all[i - 1]) }
        case .earlierDay, .laterDay:
            let later = key == .laterDay, day = cal.startOfDay(for: current.start)
            let beyond = all.filter { later ? cal.startOfDay(for: $0.start) > day : cal.startOfDay(for: $0.start) < day }
            let days = beyond.map { cal.startOfDay(for: $0.start) }
            guard let target = later ? days.min() : days.max() else { return false }
            let clock = current.start.timeIntervalSince(day)
            let nearest = beyond.filter { cal.startOfDay(for: $0.start) == target }
                .min { abs($0.start.timeIntervalSince(target) - clock) < abs($1.start.timeIntervalSince(target) - clock) }
            if let nearest { select(nearest) }
        default:
            return false
        }
        return true
    }

    /// Carries out a key on the selected event. Returns false if there was nothing for
    /// it to do, so the key press is passed on.
    @discardableResult
    func perform(_ key: EventKey) -> Bool {
        guard can(key) else { return false }
        let event = highlightedEvent
        switch (key, event) {
        case (.edit, let e?):
            selection = nil
            draft = EventDraft(e)
        case (.info, let e?): selection = anchors[e.id]
        case (.deselect, _):
            selection = nil
            highlighted = nil
        case (.next, _), (.previous, _), (.tabNext, _), (.tabPrevious, _), (.earlierDay, _), (.laterDay, _):
            return moveSelection(key)
        // On the selected event's day, or the day being viewed if none is selected.
        case (.paste, _): paste(on: event?.start ?? date)
        case (.copy, let e?): copy(e)
        case (.duplicate, let e?): duplicate(e)
        case (.cut, let e?): cut(e)
        case (.delete, let e?): delete(e)
        default: return false
        }
        return true
    }

    /// Applies a change at once, unless it repeats or has guests and so needs confirming.
    private func change(_ e: CalEvent, apply: @escaping (EKSpan) -> Void) {
        guard e.repeats || e.guests != .none else { apply(.thisEvent); return }
        let warning: String? = switch e.guests {
        case .none: nil
        case .invitedByMe: "Other people are invited. They may be sent an update."
        case .invitedByOther: "Someone else organized this event. Your change may not be kept, and other people may be told about it."
        }
        pendingChange = PendingChange(title: e.repeats ? "“\(e.title)” is a repeating event" : "Change “\(e.title)”?",
                                      message: warning, repeats: e.repeats, apply: apply)
    }
}
