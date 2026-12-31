import AlmanacCore
import EventKit
import SwiftUI

extension NSColor {
    /// Text on a light tint of this colour: darker in light mode, lighter in dark.
    var eventText: Color {
        Color(nsColor: NSColor(name: nil) { look in
            let dark = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let base = self.usingColorSpace(.sRGB) ?? self
            return base.blended(withFraction: dark ? 0.45 : 0.5, of: dark ? .white : .black) ?? base
        })
    }
}

/// Title of an all-day event, with its icon.
struct BarLabel: View {
    let event: CalEvent

    var body: some View {
        HStack(spacing: 3) {
            if let symbol = event.symbol {
                Image(systemName: symbol).foregroundStyle(Color(nsColor: event.color)).accessibilityHidden(true)
            }
            Text(event.title).foregroundStyle(event.color.eventText).lineLimit(1)
            if event.hasCall { CallIcon().foregroundStyle(event.color.eventText) }
        }
        .font(.system(size: 11, weight: .medium))
    }
}

/// Marks an event that has a video call to join, as Calendar does.
struct CallIcon: View {
    var body: some View {
        Image(systemName: "video.fill").font(.system(size: 9)).accessibilityLabel("Video call")
    }
}

/// Click to select an event, double-click to open its details, as in Calendar.
/// `anchor` distinguishes the places one event appears.
struct EventSelection: ViewModifier {
    @Environment(AppModel.self) private var model
    let event: CalEvent
    let anchor: String

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .overlay {
                if model.highlighted == event.id {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: event.color), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .onTapGesture(count: 2) { model.highlighted = event.id; model.selection = anchor }
            // Alongside, so the first click selects at once rather than waiting to see if a second follows.
            .simultaneousGesture(TapGesture().onEnded { model.highlighted = event.id; model.anchors[event.id] = anchor })
            // So that ⌘I knows where this event is.
            .onAppear { model.anchors[event.id] = anchor }
            .onDisappear { if model.anchors[event.id] == anchor { model.anchors[event.id] = nil } }
            .popover(isPresented: Binding { model.selection == anchor } set: { if !$0, model.selection == anchor { model.selection = nil } },
                     arrowEdge: .trailing) { EventDetails(event: event) }
            .contextMenu {
                Button("Get Info") { model.highlighted = event.id; model.selection = anchor }
                Button("Edit…") { model.draft = EventDraft(event) }.disabled(!event.editable)
                if let meeting = EventLinks.meeting(url: event.url, location: event.location, notes: event.notes) {
                    Button("Join \(meeting.service) Meeting") { NSWorkspace.shared.open(meeting.url) }
                }
                Divider()
                Menu("Calendar") {
                    ForEach(model.events.writableCalendars) { c in
                        // A toggle shows as a ticked item: the tick marks the event's calendar.
                        Toggle(c.title, isOn: Binding { c.id == event.calendarID } set: { if $0 { model.move(event, toCalendar: c.id) } })
                    }
                }
                .disabled(!event.editable)
                Divider()
                Button("Cut") { model.cut(event) }.disabled(!event.editable)
                Button("Copy") { model.copy(event) }
                Button("Paste") { model.paste(on: event.start) }.disabled(model.clipboard == nil)
                Button("Duplicate") { model.duplicate(event) }.disabled(model.events.writableCalendars.isEmpty)
                Button("Delete") { model.delete(event) }.disabled(!event.editable)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.selection = anchor }
    }
}

extension View {
    func selectable(_ e: CalEvent, anchor: String) -> some View { modifier(EventSelection(event: e, anchor: anchor)) }
}

struct EventDetails: View {
    @Environment(AppModel.self) private var model
    let event: CalEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(event.title).font(.title3.weight(.semibold)).textSelection(.enabled)
                Spacer()
                Circle().fill(Color(nsColor: event.color)).frame(width: 10, height: 10)
            }
            let meeting = EventLinks.meeting(url: event.url, location: event.location, notes: event.notes)
            // Links in the location and notes can be clicked; only web links are made.
            if !event.location.isEmpty {
                Text(EventLinks.linked(event.location)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Divider()
            Text(when)
            if let meeting {
                Button { NSWorkspace.shared.open(meeting.url) } label: {
                    Label("Join \(meeting.service) Meeting", systemImage: "video.fill")
                }
                .help(meeting.url.absoluteString)
            }
            if event.repeats {
                // How it repeats, where that can be put in a few words.
                Label((event.ek?.recurrenceRules).flatMap { RepeatRule($0) }?.summary() ?? "Repeats", systemImage: "repeat")
                    .foregroundStyle(.secondary)
            }
            WeatherBadge(date: event.start, large: true)
            if !event.attendees.isEmpty {
                Label(event.attendees.prefix(8).joined(separator: ", ") + (event.attendees.count > 8 ? " and \(event.attendees.count - 8) more" : ""),
                      systemImage: "person.2").foregroundStyle(.secondary)
            }
            // Event text can come from anyone who sends an invitation: only open web links.
            if let url = event.url, url != meeting?.url, ["http", "https"].contains(url.scheme?.lowercased()) {
                Link(url.absoluteString, destination: url).lineLimit(1).truncationMode(.middle)
            }
            if !event.notes.isEmpty {
                Divider()
                ScrollView { Text(EventLinks.linked(event.notes)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(maxHeight: 140)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if event.editable {
                HStack {
                    Button("Delete", role: .destructive) { model.delete(event) }
                    Spacer()
                    Button("Edit…") { model.selection = nil; model.draft = EventDraft(event) }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var when: String {
        let cal = Calendar.current
        if event.isAllDay {
            let a = event.start.formatted(date: .complete, time: .omitted)
            return cal.isDate(event.start, inSameDayAs: event.lastInstant) ? a
                : "\(event.start.formatted(date: .abbreviated, time: .omitted)) – \(event.lastInstant.formatted(date: .abbreviated, time: .omitted))"
        }
        if cal.isDate(event.start, inSameDayAs: event.end) {
            return event.start.formatted(date: .complete, time: .omitted) + "\n"
                + event.start.formatted(date: .omitted, time: .shortened) + " – " + event.end.formatted(date: .omitted, time: .shortened)
        }
        return event.start.formatted(date: .abbreviated, time: .shortened) + " –\n" + event.end.formatted(date: .abbreviated, time: .shortened)
    }
}

struct EventEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var draft: EventDraft
    /// Shows the time zone, repeat and alert rows even with the sample calendars,
    /// which have nowhere to keep them. For pictures of the editor.
    var allFields = false
    var height: CGFloat = 620
    @FocusState private var titleFocused: Bool
    /// Whether each alert's "Custom…" row is open, and the unit it counts in.
    @State private var customAlert = [false, false]
    @State private var alertUnit = [AlertOffset.Unit.minutes, .minutes]
    /// Set when a change of time zone moves the start, which mustn't also drag the end along.
    @State private var zoneMoved = false

    private static let regions = ZoneList.regions()

    var body: some View {
        let options = allFields || !model.events.isDemo
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: $draft.title, prompt: Text("New Event")).focused($titleFocused)
                    TextField("Location", text: $draft.location, prompt: Text("Add Location"))
                }
                Section {
                    Toggle("All-day", isOn: $draft.isAllDay)
                    // The times read in the event's own zone, like the zone row below them.
                    DatePicker("Starts", selection: $draft.start, displayedComponents: components)
                        .environment(\.timeZone, zone)
                    DatePicker("Ends", selection: $draft.end, in: draft.start..., displayedComponents: components)
                        .environment(\.timeZone, zone)
                    if options, !draft.isAllDay { zoneRow }
                    if let w = model.weather.day(draft.start) {
                        LabeledContent("Weather") {
                            HStack { WeatherBadge(date: draft.start, linked: false); Text(w.source == .typical ? "Typical" : w.condition.label).foregroundStyle(.secondary) }
                        }
                    }
                }
                Section {
                    Picker("Calendar", selection: $draft.calendarID) {
                        ForEach(model.events.writableCalendars) { Text($0.title).tag($0.id) }
                    }
                    if options {
                        Picker("Repeat", selection: $draft.recurrence) {
                            ForEach(EventDraft.Repeat.allCases) { Text($0 == .custom ? "Custom…" : $0.rawValue).tag($0) }
                        }
                        if draft.recurrence == .custom {
                            if draft.repeatIsOpaque {
                                Text("This event repeats in a way that can’t be shown here. It is kept as it is unless you choose something else.")
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            } else {
                                customRepeat
                            }
                        }
                        if draft.repeatRule != nil { endRepeat }
                    }
                }
                if options {
                    Section {
                        alertRows("Alert", $draft.alert, 0)
                        if case .before = draft.alert { alertRows("Second Alert", $draft.secondAlert, 1) }
                    }
                }
                Section {
                    TextField("URL", text: $draft.url, prompt: Text("Add URL"))
                    TextField("Notes", text: $draft.notes, prompt: Text("Add Notes"), axis: .vertical).lineLimit(2...6)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(draft.existing == nil ? "Add" : "Save") {
                    model.finish(draft)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 440, height: height)
        .onAppear {
            titleFocused = true
            for (i, alert) in [draft.alert, draft.secondAlert].enumerated() {
                if case .before(let s) = alert { alertUnit[i] = AlertOffset.split(s).unit }
            }
        }
        .onChange(of: draft.start) { old, new in
            if zoneMoved { zoneMoved = false; return }
            // Keep the duration when the start moves.
            draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(old))
        }
        .onChange(of: draft.recurrence) { old, new in
            // Custom starts from the choice it replaces: "Every 2 Weeks" opens as every 2 weeks.
            if new == .custom, !draft.repeatIsOpaque, let p = old.preset {
                draft.rule.unit = p.unit
                draft.rule.every = p.every
            }
        }
    }

    private var components: DatePickerComponents { draft.isAllDay ? .date : [.date, .hourAndMinute] }

    // MARK: Time zone

    private var zone: TimeZone { draft.isAllDay ? .current : draft.timeZone ?? .current }

    private func zoneName(_ z: TimeZone) -> String {
        let place = ZoneList.place(z.identifier)
        return z.abbreviation(for: draft.start).map { "\(place) (\($0))" } ?? place
    }

    private var zoneRow: some View {
        LabeledContent("Time Zone") {
            Menu(zoneName(zone)) {
                Button(zoneName(.current)) { setZone(.current) }
                Divider()
                ForEach(Self.regions) { region in
                    Menu(region.name) {
                        ForEach(region.zones, id: \.id) { z in
                            Button(z.place) { if let new = TimeZone(identifier: z.id) { setZone(new) } }
                        }
                    }
                }
            }
            .fixedSize()
        }
    }

    private func setZone(_ new: TimeZone) {
        var d = draft
        zoneMoved = d.setTimeZone(new)
        draft = d
    }

    // MARK: Repeat

    @ViewBuilder private var customRepeat: some View {
        let cal = Calendar.current
        LabeledContent("Every") {
            HStack(spacing: 6) {
                TextField("Every", value: $draft.rule.every, format: .number)
                    .labelsHidden().multilineTextAlignment(.trailing).frame(width: 44)
                Stepper("Every", value: $draft.rule.every, in: 1...999).labelsHidden()
                Picker("Unit", selection: $draft.rule.unit) {
                    ForEach(RepeatRule.Unit.allCases) { Text($0.name(draft.rule.every)).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
        }
        if draft.rule.unit == .week {
            LabeledContent("On") {
                HStack(spacing: 3) {
                    // In the order the week runs here.
                    ForEach((0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }, id: \.self) { day in
                        Toggle(cal.veryShortWeekdaySymbols[day - 1], isOn: Binding {
                            draft.rule.weekdays.contains(day)
                        } set: { on in
                            if on { draft.rule.weekdays.insert(day) } else { draft.rule.weekdays.remove(day) }
                        })
                        .toggleStyle(.button)
                        .accessibilityLabel(cal.weekdaySymbols[day - 1])
                    }
                }
            }
        }
    }

    private enum EndKind { case never, after, on }

    @ViewBuilder private var endRepeat: some View {
        Picker("End Repeat", selection: Binding<EndKind> {
            switch draft.rule.end {
            case .never: .never
            case .after: .after
            case .on: .on
            }
        } set: { kind in
            switch (kind, draft.rule.end) {
            case (.never, _): draft.rule.end = .never
            case (.after, .after), (.on, .on): break
            case (.after, _): draft.rule.end = .after(10)
            case (.on, _): draft.rule.end = .on(Calendar.current.date(byAdding: .month, value: 1, to: draft.start) ?? draft.start)
            }
        }) {
            Text("Never").tag(EndKind.never)
            Text("After").tag(EndKind.after)
            Text("On Date").tag(EndKind.on)
        }
        switch draft.rule.end {
        case .never:
            EmptyView()
        case .after(let n):
            Stepper(n == 1 ? "1 time" : "\(n) times", value: Binding { n } set: { draft.rule.end = .after($0) }, in: 1...999)
        case .on(let day):
            DatePicker("Last Day", selection: Binding { day } set: { draft.rule.end = .on($0) },
                       in: draft.start..., displayedComponents: .date)
        }
    }

    // MARK: Alerts

    private enum AlertChoice: Hashable { case none, at(TimeInterval), other, kept }

    @ViewBuilder private func alertRows(_ title: String, _ alert: Binding<EventDraft.Alert>, _ i: Int) -> some View {
        let presets = AlertOffset.presets(allDay: draft.isAllDay)
        let choice: AlertChoice = switch alert.wrappedValue {
        case .none: .none
        case .custom: .kept
        case .before(let s): !customAlert[i] && AlertOffset.isPreset(s, allDay: draft.isAllDay) ? .at(s) : .other
        }
        Picker(title, selection: Binding { choice } set: { new in
            customAlert[i] = new == .other
            switch new {
            case .none:
                alert.wrappedValue = .none
                // There is no second alert without a first.
                if i == 0 { draft.secondAlert = .none; customAlert[1] = false }
            case .at(let s):
                alert.wrappedValue = .before(s)
            case .other:
                if case .before(let s) = alert.wrappedValue {
                    alertUnit[i] = AlertOffset.split(s).unit
                } else {
                    alertUnit[i] = .minutes
                    alert.wrappedValue = .before(600)
                }
            case .kept:
                alert.wrappedValue = .custom
            }
        }) {
            Text("None").tag(AlertChoice.none)
            ForEach(presets, id: \.before) { Text($0.label).tag(AlertChoice.at($0.before)) }
            Divider()
            Text("Custom…").tag(AlertChoice.other)
            // Alerts of a kind there are no controls for: at a date, at a place.
            if i == 0, draft.originalAlert == .custom { Text("As Set Elsewhere").tag(AlertChoice.kept) }
        }
        if choice == .other, case .before(let s) = alert.wrappedValue {
            let unit = alertUnit[i], after = s < 0
            LabeledContent(after ? "After the start" : "Before the start") {
                HStack(spacing: 6) {
                    let count = Binding<Int> {
                        Int((abs(s) / unit.seconds).rounded())
                    } set: { n in
                        alert.wrappedValue = .before(AlertOffset.join(n, unit) * (after ? -1 : 1))
                    }
                    TextField("Amount", value: count, format: .number)
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 52)
                    Stepper("Amount", value: count, in: 0...9999).labelsHidden()
                    Picker("Unit", selection: Binding { unit } set: { new in
                        // The number stays; what it counts changes.
                        alertUnit[i] = new
                        alert.wrappedValue = .before(AlertOffset.join(count.wrappedValue, new) * (after ? -1 : 1))
                    }) {
                        ForEach(AlertOffset.Unit.allCases) { Text($0.name(count.wrappedValue)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }
}
