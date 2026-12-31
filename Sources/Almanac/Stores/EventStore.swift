import AlmanacCore
import AppKit
import EventKit
import Observation

struct CalendarInfo: Identifiable, Hashable {
    let id: String, title: String, account: String
    let color: NSColor
    let writable: Bool
}

struct CalEvent: Identifiable, Equatable {
    enum Kind { case standard, birthday, holiday }
    /// Whether other people are on the event, and so may hear about changes to it.
    enum Guests { case none, invitedByMe, invitedByOther }

    let id: String
    var title: String
    var start: Date, end: Date
    var isAllDay: Bool
    var calendarID: String
    var color: NSColor
    var editable: Bool
    var location = "", notes = ""
    var url: URL?
    var attendees: [String] = []
    var kind = Kind.standard
    var guests = Guests.none
    /// Whether the event has a link for joining a video call. Worked out once,
    /// when the event is loaded, since the grids ask for every event they draw.
    private(set) var hasCall = false
    var ek: EKEvent?

    var repeats: Bool { ek?.hasRecurrenceRules ?? false }
    /// All-day events, and timed ones of a day or more, are drawn as bars.
    var isBar: Bool { isAllDay || end.timeIntervalSince(start) >= 86_400 }
    /// Icon before the title, following Apple's Calendar.
    var symbol: String? {
        switch kind {
        case .birthday: "gift.circle.fill"
        case .holiday: "star.circle.fill"
        case .standard: isAllDay ? "calendar.circle.fill" : nil
        }
    }

    /// EventKit has no public flag for holiday calendars, so they are recognised as
    /// read-only calendars with "holiday" in the name, in the languages Apple and Google use.
    static func isHolidayCalendar(title: String, writable: Bool) -> Bool {
        let words = ["holiday", "feiertag", "férié", "festivo", "festivi", "feriado", "feestdag",
                     "helgdag", "helligdag", "祝日", "节假日", "節假日", "공휴일"]
        return !writable && words.contains { title.localizedCaseInsensitiveContains($0) }
    }

    /// Looks for a video call link, after the URL, location or notes have been set.
    mutating func findCall() {
        hasCall = EventLinks.meeting(url: url, location: location, notes: notes) != nil
    }

    /// The last moment that belongs to the event (ends are exclusive).
    var lastInstant: Date { max(start, end.addingTimeInterval(-1)) }

    static func order(_ a: CalEvent, _ b: CalEvent) -> Bool {
        if a.isBar != b.isBar { return a.isBar }
        if a.start != b.start { return a.start < b.start }
        if a.end != b.end { return a.end > b.end }
        return (a.title, a.id) < (b.title, b.id)
    }
}

/// The editable fields of an event, for both new and existing events.
struct EventDraft: Identifiable {
    enum Repeat: String, CaseIterable, Identifiable {
        case never = "Never", daily = "Every Day", weekly = "Every Week", biweekly = "Every 2 Weeks"
        case monthly = "Every Month", yearly = "Every Year", custom = "Custom"
        var id: Self { self }

        /// What the ready-made choices stand for.
        var preset: (unit: RepeatRule.Unit, every: Int)? {
            switch self {
            case .daily: (.day, 1)
            case .weekly: (.week, 1)
            case .biweekly: (.week, 2)
            case .monthly: (.month, 1)
            case .yearly: (.year, 1)
            case .never, .custom: nil
            }
        }
    }
    /// Seconds before the start (negative: after). `.custom` stands for alerts the
    /// editor can't show, such as one at a place, and keeps whatever the event has.
    enum Alert: Hashable { case none, before(TimeInterval), custom }

    let id = UUID()
    var existing: CalEvent?
    var title = "", location = "", notes = "", url = ""
    var isAllDay = false
    var start: Date, end: Date       // for all-day events `end` is the last day, inclusive
    var calendarID: String
    var recurrence = Repeat.never
    /// The details when `recurrence` is custom, and when the repeating ends for any choice.
    var rule = RepeatRule()
    var alert = Alert.none, secondAlert = Alert.none
    /// The zone the event's times are given in. Nil leaves that to the calendar,
    /// which uses the Mac's zone for a new event.
    var timeZone: TimeZone?
    fileprivate(set) var originalRecurrence = Repeat.never, originalRule = RepeatRule()
    fileprivate(set) var originalAlert = Alert.none, originalSecondAlert = Alert.none
    fileprivate(set) var originalTimeZone: TimeZone?
    /// The event repeats in a way the editor has no controls for ("the first Monday
    /// of the month"). It shows as Custom, and is kept as it is unless another
    /// choice is made.
    fileprivate(set) var repeatIsOpaque = false

    init(start: Date, end: Date, isAllDay: Bool, calendarID: String) {
        self.start = start; self.end = end; self.isAllDay = isAllDay; self.calendarID = calendarID
    }

    init(_ e: CalEvent) {
        existing = e
        title = e.title; location = e.location; notes = e.notes
        url = e.url?.absoluteString ?? ""
        isAllDay = e.isAllDay
        start = e.start
        end = e.isAllDay ? e.lastInstant : e.end
        calendarID = e.calendarID
        if let ek = e.ek {
            setRepeat(from: ek.recurrenceRules ?? [], weekday: Calendar.current.component(.weekday, from: e.start))
            (alert, secondAlert) = Alert.pair(ek.alarms)
            if !e.isAllDay { timeZone = ek.timeZone }
        }
        originalRecurrence = recurrence; originalRule = rule
        originalAlert = alert; originalSecondAlert = secondAlert
        originalTimeZone = timeZone
    }

    /// Reads an event's repeat rules: a ready-made choice where they amount to one,
    /// Custom with its details where the editor can show them, Custom alone where it can't.
    mutating func setRepeat(from rules: [EKRecurrenceRule], weekday: Int) {
        guard !rules.isEmpty else { return }
        guard let r = RepeatRule(rules) else {
            recurrence = .custom
            repeatIsOpaque = true
            return
        }
        rule = r
        let plain = r.weekdays.isEmpty || r.weekdays == [weekday]
        recurrence = Repeat.allCases.first { c in
            c.preset.map { plain && $0.unit == r.unit && $0.every == r.every } ?? false
        } ?? .custom
    }

    /// The repeat that the choices add up to. Nil for an event that doesn't repeat,
    /// and for one whose repeat is being kept as it is.
    var repeatRule: RepeatRule? {
        switch recurrence {
        case .never: nil
        case .custom: repeatIsOpaque ? nil : rule
        default: recurrence.preset.map { RepeatRule(unit: $0.unit, every: $0.every, end: rule.end) }
        }
    }

    /// Whether the event's repeat rules need writing. They are left alone otherwise,
    /// so one made elsewhere survives an edit to something else.
    var repeatChanged: Bool {
        if recurrence != originalRecurrence { return true }
        switch recurrence {
        case .never: return false
        case .custom: return !repeatIsOpaque && rule != originalRule
        default: return rule.end != originalRule.end
        }
    }

    var alertsChanged: Bool { alert != originalAlert || secondAlert != originalSecondAlert }

    /// Changes the zone and keeps the times as they read: 3 PM stays 3 PM, there.
    /// Returns whether the start moved.
    @discardableResult
    mutating func setTimeZone(_ new: TimeZone) -> Bool {
        let old = timeZone ?? .current
        timeZone = new
        guard !isAllDay, old.identifier != new.identifier else { return false }
        let moved = ZoneList.keepingClock(start, from: old, to: new)
        end = ZoneList.keepingClock(end, from: old, to: new)
        defer { start = moved }
        return moved != start
    }

    /// A draft for a new event with the same details as `e`, for Copy and Duplicate.
    /// The copy is a single event: it doesn't repeat, and it has no guests. Its alerts
    /// come along, unless they are of a kind that can't be rebuilt from a draft.
    static func copy(of e: CalEvent) -> EventDraft {
        var d = EventDraft(e)
        d.existing = nil
        d.recurrence = .never; d.originalRecurrence = .never
        d.rule = RepeatRule(); d.originalRule = RepeatRule()
        d.repeatIsOpaque = false
        if d.alert == .custom { d.alert = .none; d.secondAlert = .none }
        d.originalAlert = .none; d.originalSecondAlert = .none
        d.originalTimeZone = nil
        return d
    }
}

@MainActor @Observable
final class EventStore {
    enum Access { case unknown, granted, denied }

    private(set) var access = Access.unknown
    private(set) var calendars: [CalendarInfo] = []
    private(set) var events: [CalEvent] = []
    /// Bumped whenever the underlying database changes.
    private(set) var revision = 0
    var hidden: Set<String> {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: "hiddenCalendars") }
    }
    var errorMessage: String?

    let isDemo: Bool
    private let ek = EKEventStore()
    private var loaded: DateInterval?
    private var demoEvents: [CalEvent] = []
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(demo: Bool) {
        isDemo = demo
        hidden = demo ? [] : Set(UserDefaults.standard.stringArray(forKey: "hiddenCalendars") ?? [])
        if demo {
            (calendars, demoEvents) = DemoData.make()
            access = .granted
        }
    }

    func start() async {
        guard !isDemo, observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: ek, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
        do {
            access = try await ek.requestFullAccessToEvents() ? .granted : .denied
        } catch {
            access = .denied
        }
        reload()
    }

    var visibleEvents: [CalEvent] { events.filter { !hidden.contains($0.calendarID) } }
    var writableCalendars: [CalendarInfo] { calendars.filter(\.writable) }

    var defaultCalendarID: String? {
        if let id = ek.defaultCalendarForNewEvents?.calendarIdentifier, !isDemo,
           writableCalendars.contains(where: { $0.id == id }) { return id }
        return writableCalendars.first?.id
    }

    /// Makes sure events for `range` are in memory, with room to scroll either side.
    func load(_ range: DateInterval) {
        if let loaded, loaded.start <= range.start, loaded.end >= range.end { return }
        let pad: TimeInterval = 60 * 86_400
        loaded = DateInterval(start: range.start - pad, end: range.end + pad)
        fetch()
    }

    private func reload() {
        guard access == .granted else { return }
        if !isDemo {
            calendars = ek.calendars(for: .event)
                .map { CalendarInfo(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "Other",
                                    color: $0.color, writable: $0.allowsContentModifications) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        fetch()
        revision += 1
    }

    private func fetch() {
        guard access == .granted, let loaded else { return }
        events = query(loaded).sorted(by: CalEvent.order)
    }

    private func query(_ r: DateInterval) -> [CalEvent] {
        if isDemo { return demoEvents.filter { $0.start < r.end && $0.end > r.start } }
        let p = ek.predicateForEvents(withStart: r.start, end: r.end, calendars: nil)
        return ek.events(matching: p).map(Self.convert)
    }

    /// How many years either side of today a search covers: one to begin with, then
    /// further each time it is asked to.
    static let searchYears = [1, 5, 10]

    /// The stretch of time a search covers.
    static func searchRange(around date: Date, years: Int) -> DateInterval {
        let span = TimeInterval(years) * 366 * 86_400
        return DateInterval(start: date - span, end: date + span)
    }

    /// The same stretch in pieces of two years, because EventKit looks at no more than
    /// four years in one go and quietly cuts a longer request short.
    static func searchWindows(around date: Date, years: Int) -> [DateInterval] {
        let year: TimeInterval = 366 * 86_400
        return stride(from: -years, to: years, by: 2).map {
            DateInterval(start: date + TimeInterval($0) * year, end: date + TimeInterval(min($0 + 2, years)) * year)
        }
    }

    /// Text search over `years` either side of `date`, earliest first.
    func search(_ text: String, around date: Date, years: Int = 1) -> [CalEvent] {
        let words = text.split(separator: " ").map(String.init)
        guard !words.isEmpty, access == .granted else { return [] }
        // An event that runs across two pieces is found in both.
        var seen = Set<String>()
        return Self.searchWindows(around: date, years: years).flatMap(query)
            .filter { seen.insert($0.id).inserted }
            .filter { e in
                !hidden.contains(e.calendarID) && words.allSatisfy { w in
                    [e.title, e.location, e.notes].contains { $0.localizedStandardContains(w) }
                }
            }
            .sorted { $0.start < $1.start }
    }

    private static func convert(_ e: EKEvent) -> CalEvent {
        var event = CalEvent(id: "\(e.calendarItemIdentifier)@\(e.startDate.timeIntervalSince1970)",
                 title: e.title?.isEmpty == false ? e.title : "New Event",
                 start: e.startDate, end: max(e.startDate, e.endDate), isAllDay: e.isAllDay,
                 calendarID: e.calendar?.calendarIdentifier ?? "", color: e.calendar?.color ?? .systemBlue,
                 editable: e.calendar?.allowsContentModifications ?? false,
                 location: e.location ?? "", notes: e.notes ?? "", url: e.url,
                 attendees: (e.attendees ?? []).compactMap(\.name), kind: kind(of: e), guests: guests(of: e), ek: e)
        event.findCall()
        return event
    }

    private static func guests(of e: EKEvent) -> CalEvent.Guests {
        guard e.hasAttendees else { return .none }
        return e.organizer.map(\.isCurrentUser) == false ? .invitedByOther : .invitedByMe
    }

    private static func kind(of e: EKEvent) -> CalEvent.Kind {
        guard let c = e.calendar else { return .standard }
        if c.type == .birthday || e.birthdayContactIdentifier != nil { return .birthday }
        return CalEvent.isHolidayCalendar(title: c.title, writable: c.allowsContentModifications) ? .holiday : .standard
    }

    // MARK: Changes

    /// A new event can be undone, which removes it. So can a change to one event,
    /// which puts its details back; a change to "all future events" can't, and nor
    /// can one that starts or stops an event repeating.
    @discardableResult
    func save(_ d: EventDraft, span: EKSpan, undo: UndoManager? = nil, name: String? = nil) -> Bool {
        let cal = Calendar.current
        var start = d.start, end = d.end
        if d.isAllDay {
            start = cal.startOfDay(for: start)
            // EventKit all-day ends are inclusive: any moment of the last day.
            end = cal.adding(days: 1, to: cal.startOfDay(for: max(d.start, d.end))).addingTimeInterval(-1)
        }
        end = max(start, end)
        let title = d.title.trimmingCharacters(in: .whitespaces)
        let url = d.url.isEmpty ? nil : URL(string: d.url)

        if isDemo {
            guard let c = calendars.first(where: { $0.id == d.calendarID }) else { return false }
            var e = CalEvent(id: d.existing?.id ?? UUID().uuidString, title: title.isEmpty ? "New Event" : title,
                             start: start, end: end, isAllDay: d.isAllDay, calendarID: c.id, color: c.color, editable: true)
            e.location = d.location; e.notes = d.notes; e.url = url
            e.attendees = d.existing?.attendees ?? []; e.guests = d.existing?.guests ?? .none
            e.findCall()
            let old = demoEvents.first { $0.id == e.id }
            demoEvents.removeAll { $0.id == e.id }
            demoEvents.append(e)
            fetch()
            if let old {
                let name = name ?? "Edit Event"
                register(undo, name) { $0.revert(to: old, undo: $1, name: name) }
            } else {
                let name = name ?? "New Event"
                register(undo, name) { $0.remove(e, span: .thisEvent, whole: true, undo: $1, name: name) }
            }
            return true
        }

        let isNew = d.existing?.ek == nil
        let e = d.existing?.ek ?? EKEvent(eventStore: ek)
        let before = isNew ? nil : Fields(e)
        e.title = title.isEmpty ? "New Event" : title
        e.isAllDay = d.isAllDay
        e.startDate = start; e.endDate = end
        if (e.location ?? "") != d.location { e.location = d.location }
        if (e.notes ?? "") != d.notes { e.notes = d.notes }
        if e.url != url { e.url = url }
        if e.calendar?.calendarIdentifier != d.calendarID { e.calendar = ek.calendar(withIdentifier: d.calendarID) }
        if !d.isAllDay, let zone = d.timeZone, zone.identifier != d.originalTimeZone?.identifier { e.timeZone = zone }
        // Only touch rules and alerts the user changed, so ones made elsewhere survive.
        if d.repeatChanged { e.recurrenceRules = d.repeatRule.map { [$0.ek] } }
        if d.alertsChanged, d.alert != .custom {
            let alarms = EventDraft.Alert.alarms(d.alert, d.secondAlert)
            e.alarms = alarms.isEmpty ? nil : alarms
        }
        guard commit(e, { try ek.save(e, span: span, commit: true) }) else { return false }
        if isNew {
            let name = name ?? "New Event", made = Self.convert(e)
            register(undo, name) { $0.remove(made, span: .thisEvent, whole: true, undo: $1, name: name) }
        } else if let before, span == .thisEvent, !d.repeatChanged {
            let name = name ?? "Edit Event"
            register(undo, name) { $0.revert(e, to: before, undo: $1, name: name) }
        }
        return true
    }

    @discardableResult
    func move(_ event: CalEvent, start: Date, end: Date, span: EKSpan, undo: UndoManager?) -> Bool {
        let ok: Bool
        if let e = event.ek {
            e.startDate = start
            e.endDate = event.isAllDay ? end.addingTimeInterval(-1) : end
            ok = commit(e) { try ek.save(e, span: span, commit: true) }
        } else {
            guard let i = demoEvents.firstIndex(where: { $0.id == event.id }) else { return false }
            demoEvents[i].start = start; demoEvents[i].end = end
            fetch()
            ok = true
        }
        if ok, span == .thisEvent {
            undo?.registerUndo(withTarget: self) { store in
                MainActor.assumeIsolated {
                    _ = store.move(event, start: event.start, end: event.end, span: span, undo: nil)
                }
            }
            undo?.setActionName("Move Event")
        }
        return ok
    }

    /// Deleting one event can be undone, which puts back a copy of it. Two things
    /// can't be: "all future events", and an event with guests, since EventKit
    /// doesn't let an app write the guest list. One occurrence of a repeating event
    /// comes back as an event of its own, no longer part of the series.
    @discardableResult
    func delete(_ event: CalEvent, span: EKSpan, undo: UndoManager? = nil) -> Bool {
        remove(event, span: span, whole: false, undo: undo, name: "Delete Event")
    }

    // MARK: Undo

    /// Registers `work` as the way to undo what was just done. `work` is handed the
    /// undo manager so that it can register its own reverse, which Redo then runs.
    private func register(_ undo: UndoManager?, _ name: String, _ work: @escaping (EventStore, UndoManager?) -> Void) {
        guard let undo else { return }
        undo.registerUndo(withTarget: self) { [weak undo] store in
            MainActor.assumeIsolated { work(store, undo) }
        }
        undo.setActionName(name)
    }

    /// `whole` is for taking back an event that was just made: it goes entirely, with
    /// any repeats, and comes back the same way.
    @discardableResult
    private func remove(_ event: CalEvent, span: EKSpan, whole: Bool, undo: UndoManager?, name: String) -> Bool {
        let restorable = whole || (span == .thisEvent && event.guests == .none)
        let removed: Removed
        if let e = event.ek {
            // Read before removing: the event can't be relied on afterwards.
            removed = Removed(event: event, fields: restorable ? Fields(e) : nil, whole: whole)
            guard commit(e, { try ek.remove(e, span: whole ? .futureEvents : span, commit: true) }) else { return false }
        } else {
            // As it is now, which may not be how the caller last saw it.
            guard let current = demoEvents.first(where: { $0.id == event.id }) else { return false }
            removed = Removed(event: current, fields: nil, whole: whole)
            demoEvents.removeAll { $0.id == event.id }
            fetch()
        }
        if restorable { register(undo, name) { $0.restore(removed, undo: $1, name: name) } }
        return true
    }

    /// What can be read from one of EventKit's events and written to another, or back
    /// to the same one: everything about it but its guests.
    private struct Fields {
        let title: String?, location: String?, notes: String?, url: URL?
        let start: Date, end: Date, isAllDay: Bool
        let timeZone: TimeZone?, availability: EKEventAvailability
        let calendar: EKCalendar?
        let place: EKStructuredLocation?, alarms: [EKAlarm], rules: [EKRecurrenceRule]

        init(_ e: EKEvent) {
            title = e.title; location = e.location; notes = e.notes; url = e.url
            start = e.startDate; end = e.endDate; isAllDay = e.isAllDay
            timeZone = e.timeZone; availability = e.availability
            calendar = e.calendar
            place = e.structuredLocation?.copy() as? EKStructuredLocation
            alarms = (e.alarms ?? []).compactMap { $0.copy() as? EKAlarm }
            rules = (e.recurrenceRules ?? []).compactMap { $0.copy() as? EKRecurrenceRule }
        }

        /// The repeat rules are only written when `repeats` is set: for one occurrence
        /// they belong to the series, not to it.
        func write(to e: EKEvent, repeats: Bool) {
            e.title = title; e.notes = notes; e.url = url
            e.isAllDay = isAllDay
            e.startDate = start; e.endDate = end
            if !isAllDay { e.timeZone = timeZone }
            if e.calendar?.calendarIdentifier != calendar?.calendarIdentifier { e.calendar = calendar }
            // The place carries the address and the map pin; the plain text is the fallback.
            if let place {
                e.structuredLocation = place.copy() as? EKStructuredLocation
            } else {
                e.structuredLocation = nil
                e.location = location
            }
            e.alarms = alarms.isEmpty ? nil : alarms.compactMap { $0.copy() as? EKAlarm }
            if repeats, !rules.isEmpty { e.recurrenceRules = rules.compactMap { $0.copy() as? EKRecurrenceRule } }
            // Availability can't be set in every kind of calendar.
            if e.availability != availability,
               e.calendar?.supportedEventAvailabilities.contains(EventStore.mask(availability)) == true {
                e.availability = availability
            }
        }
    }

    /// A deleted event, and for one of EventKit's what it takes to make it again.
    private struct Removed {
        let event: CalEvent
        let fields: Fields?
        let whole: Bool
    }

    /// Undoes a delete. Registers the delete again, which Redo then runs.
    private func restore(_ r: Removed, undo: UndoManager?, name: String) {
        let restored: CalEvent
        if let f = r.fields {
            let e = EKEvent(eventStore: ek)
            f.write(to: e, repeats: r.whole)
            guard commit(e, { try ek.save(e, span: .thisEvent, commit: true) }) else { return }
            restored = Self.convert(e)
        } else if isDemo {
            demoEvents.append(r.event)
            fetch()
            restored = r.event
        } else {
            return
        }
        register(undo, name) { $0.remove(restored, span: .thisEvent, whole: r.whole, undo: $1, name: name) }
    }

    /// Puts an edited event back the way it was, and registers the reverse.
    private func revert(_ e: EKEvent, to f: Fields, undo: UndoManager?, name: String) {
        let now = Fields(e)
        f.write(to: e, repeats: false)
        guard commit(e, { try ek.save(e, span: .thisEvent, commit: true) }) else { return }
        register(undo, name) { $0.revert(e, to: now, undo: $1, name: name) }
    }

    /// The same for a sample event.
    private func revert(to event: CalEvent, undo: UndoManager?, name: String) {
        guard let i = demoEvents.firstIndex(where: { $0.id == event.id }) else { return }
        let now = demoEvents[i]
        demoEvents[i] = event
        fetch()
        register(undo, name) { $0.revert(to: now, undo: $1, name: name) }
    }

    nonisolated private static func mask(_ a: EKEventAvailability) -> EKCalendarEventAvailabilityMask {
        switch a {
        case .busy: .busy
        case .free: .free
        case .tentative: .tentative
        case .unavailable: .unavailable
        default: []
        }
    }

    @discardableResult
    private func commit(_ e: EKEvent, _ work: () throws -> Void) -> Bool {
        do {
            try work()
            reload()
            return true
        } catch {
            e.rollback()
            errorMessage = error.localizedDescription
            reload()
            return false
        }
    }
}
