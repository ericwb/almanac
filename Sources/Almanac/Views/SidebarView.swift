import AlmanacCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.events
        Group {
            if store.access == .denied {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Almanac can’t see your calendars.").font(.headline)
                    Text("Allow Full Access for Almanac in Privacy & Security settings, then reopen it.").font(.callout).foregroundStyle(.secondary)
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                    }
                }
                .padding()
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                List {
                    ForEach(accounts, id: \.self) { account in
                        Section(account) {
                            ForEach(store.calendars.filter { $0.account == account }) { row($0) }
                        }
                    }
                }
                .listStyle(.sidebar)
                .softTopEdge()
            }
        }
        // An inset rather than a stack, so the list fills the sidebar up to the window's top edge.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniMonth(month: model.date, selected: model.date, showsStepper: true) { model.go(to: $0) }
                .padding(12)
        }
    }

    private var accounts: [String] {
        var seen = Set<String>()
        return model.events.calendars.map(\.account).filter { seen.insert($0).inserted }
    }

    private func row(_ c: CalendarInfo) -> some View {
        let store = model.events
        return Toggle(isOn: Binding { !store.hidden.contains(c.id) } set: { on in
            if on { store.hidden.remove(c.id) } else { store.hidden.insert(c.id) }
        }) { Text(c.title).lineLimit(1) }
            .toggleStyle(CalendarCheckbox(color: Color(nsColor: c.color)))
    }
}

private extension View {
    /// Keeps the strip behind the window buttons see-through, so the sidebar reads as one panel.
    @ViewBuilder func softTopEdge() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
    }
}

/// Checkbox filled with the calendar's own colour.
struct CalendarCheckbox: ToggleStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 3.5)
                    .fill(configuration.isOn ? color : .clear)
                    .strokeBorder(configuration.isOn ? color : .secondary.opacity(0.6))
                    .overlay {
                        if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
                    }
                    .frame(width: 14, height: 14)
                configuration.label
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct MiniMonth: View {
    @Environment(AppModel.self) private var model
    let month: Date
    var selected: Date?
    var showsStepper = false
    var large = false
    let pick: (Date) -> Void
    @State private var offset = 0

    var body: some View {
        let cal = Calendar.current
        let shown = cal.date(byAdding: .month, value: offset, to: cal.startOfMonth(for: month))!
        let first = cal.startOfWeek(for: shown)
        VStack(spacing: large ? 5 : 3) {
            HStack(spacing: 10) {
                Text(shown, format: large ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
                    .font(large ? .title3.weight(.semibold) : .callout.weight(.semibold))
                    .foregroundStyle(large && cal.isDate(shown, equalTo: model.now, toGranularity: .month) ? Color.red : .primary)
                Spacer()
                if showsStepper {
                    Group {
                        Button("Previous Month", systemImage: "chevron.left") { offset -= 1 }
                        Button("Next Month", systemImage: "chevron.right") { offset += 1 }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(cal.veryShortWeekdaySymbols[(cal.firstWeekday - 1 + i) % 7])
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<6, id: \.self) { w in
                HStack(spacing: 0) {
                    ForEach(cal.week(startingAt: cal.adding(days: w * 7, to: first)), id: \.self) { day($0, in: shown) }
                }
            }
        }
        .onChange(of: month) { offset = 0 }
    }

    private func day(_ d: Date, in shown: Date) -> some View {
        let cal = Calendar.current
        let today = cal.isDate(d, inSameDayAs: model.now)
        let isSelected = selected.map { cal.isDate($0, inSameDayAs: d) } ?? false
        let inMonth = cal.isDate(d, equalTo: shown, toGranularity: .month)
        return Button { pick(d) } label: {
            Text("\(cal.component(.day, from: d))")
                .font(.system(size: large ? 13 : 11, weight: today || isSelected ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(today && inMonth ? AnyShapeStyle(.white) : inMonth ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(maxWidth: .infinity)
                .frame(height: large ? 24 : 20)
                .background {
                    if today && inMonth { Circle().fill(.red) }
                    else if isSelected && inMonth { Circle().fill(.gray.opacity(0.3)) }
                }
                .overlay(alignment: .bottom) {
                    // Year view: just the sky, under each day of the month.
                    if large, inMonth, let w = model.weather.day(d) {
                        ConditionIcon(condition: w.condition, muted: w.source == .typical)
                            .font(.system(size: 9)).opacity(w.source == .typical ? 0.6 : 1).frame(height: 11).offset(y: 10)
                    }
                }
                .padding(.bottom, large ? 11 : 0)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.weather.day(d).map { $0.summary(model.weather.unit) } ?? "")
    }
}

struct YearView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .year, for: model.date)!.start
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 28)], spacing: 24) {
                ForEach(0..<12, id: \.self) { m in
                    MiniMonth(month: cal.date(byAdding: .month, value: m, to: start)!, selected: nil, large: true) {
                        model.go(to: $0)
                        model.mode = .day
                    }
                }
            }
            .padding(18)
        }
    }
}
