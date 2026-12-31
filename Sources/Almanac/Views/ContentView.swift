import AlmanacCore
import EventKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo

    var body: some View {
        @Bindable var model = model
        @Bindable var events = model.events
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HeaderView()
                    switch model.mode {
                    case .day: DayView()
                    case .week: WeekView(days: Calendar.current.week(startingAt: model.weekStart))
                    case .month: MonthView()
                    case .year: YearView()
                    }
                }
                if !model.searchText.isEmpty {
                    Divider()
                    SearchResults().frame(width: 260).background(SearchRegion())
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
        .navigationTitle("Almanac")
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("New Event", systemImage: "plus") { model.newEvent() }
                    .disabled(model.events.writableCalendars.isEmpty)
                    .help("Create a new event")
            }
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $model.mode) {
                    ForEach(ViewMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 280)
            }
            ToolbarItem(placement: .primaryAction) { SearchControl() }
        }
        .onChange(of: model.mode) { model.modeChanged() }
        .onChange(of: undo, initial: true) { model.undoManager = undo }
        .sheet(item: $model.draft, onDismiss: model.editorClosed) { EventEditor(draft: $0) }
        .sheet(isPresented: $model.showsPlacePicker) { PlacePicker() }
        .confirmationDialog(model.pendingChange?.title ?? "",
                            isPresented: Binding { model.pendingChange != nil } set: { if !$0 { model.pendingChange = nil } },
                            presenting: model.pendingChange) { change in
            let role: ButtonRole? = change.isDelete ? .destructive : nil
            if change.repeats {
                Button(change.isDelete ? "Delete Only This Event" : "Change Only This Event", role: role) { change.apply(.thisEvent) }
                Button(change.isDelete ? "Delete All Future Events" : "Change All Future Events", role: role) { change.apply(.futureEvents) }
            } else {
                Button(change.isDelete ? "Delete" : "Change Event", role: role) { change.apply(.thisEvent) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            if let message = change.message { Text(message) }
        }
        .alert("The change couldn’t be saved", isPresented: Binding { events.errorMessage != nil } set: { if !$0 { events.errorMessage = nil } }) {
            Button("OK") {}
        } message: { Text(events.errorMessage ?? "") }
    }
}

/// "December 2026" with the Today stepper, as in Calendar.
struct HeaderView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            title.font(.system(size: 28))
                .lineLimit(1)
            Spacer()
            WeatherStatus()
            HStack(spacing: 6) {
                arrow("Previous", "chevron.left", -1)
                Button("Today") { model.go(to: .now) }.buttonBorderShape(.capsule)
                arrow("Next", "chevron.right", 1)
            }
            .controlSize(.large)
            // Grey fill rather than glass, which all but disappears on the white page.
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func arrow(_ name: String, _ symbol: String, _ step: Int) -> some View {
        Button { model.step(step) } label: {
            // Sized so the circle is as tall as the Today button.
            Image(systemName: symbol).frame(width: 18, height: 18)
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(name)
        .help(name)
    }

    private var title: Text {
        let d = model.mode == .week ? Calendar.current.adding(days: 3, to: model.weekStart) : model.date
        let year = Text(d, format: .dateTime.year())
        switch model.mode {
        case .year: return year.bold()
        case .day: return Text(d, format: .dateTime.month(.wide).day().year()).bold()
        default: return Text(d, format: .dateTime.month(.wide)).bold() + Text(" ") + year
        }
    }
}

struct SearchResults: View {
    @Environment(AppModel.self) private var model
    @State private var results: [CalEvent] = []
    @State private var searched = false
    /// How many years either side of today are searched. Starts over with each new search panel.
    @State private var years = EventStore.searchYears[0]

    var body: some View {
        ScrollViewReader { proxy in
            List(results) { e in
                Button { model.go(to: e.start) } label: {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: e.color)).frame(width: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).fontWeight(.medium).lineLimit(2)
                            Text(e.start, format: e.isAllDay ? .dateTime.weekday().month().day().year()
                                 : .dateTime.weekday().month().day().year().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(e.id)
            }
            .overlay { if searched, results.isEmpty { ContentUnavailableView.search(text: model.searchText) } }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .task(id: "\(model.searchText)|\(model.events.revision)|\(years)") {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                results = model.events.search(model.searchText, around: .now, years: years)
                searched = true
                // The list runs from the earliest: open it at what's coming up, not years back.
                // Once the rows are there to scroll to, which they aren't yet.
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                if let next = results.first(where: { $0.end >= .now }) ?? results.last {
                    proxy.scrollTo(next.id, anchor: .top)
                }
            }
        }
    }

    /// Says how far the search reaches, and offers to go further.
    private var footer: some View {
        let range = EventStore.searchRange(around: .now, years: years)
        let further = EventStore.searchYears.first { $0 > years }
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 6) {
                Text("\(range.start, format: .dateTime.month(.abbreviated).year()) – \(range.end, format: .dateTime.month(.abbreviated).year())")
                    .foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if let further {
                    Button("Search \(further) Years") { years = further }
                        .buttonStyle(.link)
                        .help("Look \(further) years either side of today")
                }
            }
            .font(.caption)
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .background(.bar)
    }
}
