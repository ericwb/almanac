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
            .simultaneousGesture(TapGesture().onEnded { model.highlighted = event.id })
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
            if event.repeats { Label("Repeats", systemImage: "repeat").foregroundStyle(.secondary) }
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
    @FocusState private var titleFocused: Bool

    private let alerts: [(String, TimeInterval)] = [
        ("At time of event", 0), ("5 minutes before", 300), ("15 minutes before", 900),
        ("30 minutes before", 1800), ("1 hour before", 3600), ("1 day before", 86_400),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: $draft.title, prompt: Text("New Event")).focused($titleFocused)
                    TextField("Location", text: $draft.location, prompt: Text("Add Location"))
                }
                Section {
                    Toggle("All-day", isOn: $draft.isAllDay)
                    DatePicker("Starts", selection: $draft.start, displayedComponents: components)
                    DatePicker("Ends", selection: $draft.end, in: draft.start..., displayedComponents: components)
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
                    if !model.events.isDemo {
                        Picker("Repeat", selection: $draft.recurrence) {
                            ForEach(EventDraft.Repeat.allCases.filter { $0 != .custom || draft.originalRecurrence == .custom }) {
                                Text($0.rawValue).tag($0)
                            }
                        }
                        Picker("Alert", selection: $draft.alert) {
                            Text("None").tag(EventDraft.Alert.none)
                            ForEach(alerts, id: \.1) { Text($0.0).tag(EventDraft.Alert.before($0.1)) }
                            if draft.originalAlert == .custom { Text("Custom").tag(EventDraft.Alert.custom) }
                        }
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
        .frame(width: 440, height: 560)
        .onAppear { titleFocused = true }
        .onChange(of: draft.start) { old, new in
            // Keep the duration when the start moves.
            draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(old))
        }
    }

    private var components: DatePickerComponents { draft.isAllDay ? .date : [.date, .hourAndMinute] }
}
