import AlmanacCore
import SwiftUI

/// Hour grid for one or more days: the Week view, and the left side of Day.
struct WeekView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let days: [Date]
    var showsHeader = true

    static let gutter: CGFloat = 58
    static let hour: CGFloat = 50
    private let lane: CGFloat = 20

    @State private var newRange: (day: Int, from: Int, to: Int)?
    /// How far a swipe has moved the day columns sideways, in points.
    @State private var slide: CGFloat = 0
    /// True from the start of a swipe until the columns have settled.
    @State private var sliding = false
    @State private var settling = false

    /// The days drawn, each with its column number: the visible ones, plus a page either
    /// side while a swipe is moving them, so there is something to slide into view.
    private var strip: [(offset: Int, element: Date)] {
        let cal = Calendar.current
        let extra = sliding ? days.count : 0
        return (-extra..<(days.count + extra)).map { ($0, cal.adding(days: $0, to: days[0])) }
    }

    var body: some View {
        GeometryReader { geo in
            let col = max(1, (geo.size.width - Self.gutter) / CGFloat(days.count))
            let page = col * CGFloat(days.count)
            VStack(spacing: 0) {
                if showsHeader { header(col) }
                allDay(col)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) { grid(col) }
                        .onAppear {
                            let h = Calendar.current.component(.hour, from: .now)
                            let hasToday = days.contains { Calendar.current.isDateInToday($0) }
                            proxy.scrollTo(hasToday ? max(0, min(h - 2, 14)) : 7, anchor: .top)
                        }
                        // A key moved the selection: bring that hour into sight, if it isn't.
                        .onChange(of: model.revealed) {
                            guard let e = model.highlightedEvent, !e.isBar else { return }
                            proxy.scrollTo(Calendar.current.component(.hour, from: e.start))
                        }
                }
            }
            // A two-finger swipe moves the days with the fingers and settles on a day.
            .background(SwipeCatcher(unit: col, limit: page, onStep: { model.step($0) }, onSlide: { v in
                guard !settling else { return }
                sliding = true
                slide = v
            }, onSettle: { settle($0, unit: col) }))
        }
    }

    /// Finishes a swipe: glides on by that many columns, then makes those the days shown.
    private func settle(_ steps: Int, unit: CGFloat) {
        guard !settling else { return }
        settling = true
        sliding = true
        let time = PageSlide.glide(steps: steps, reduceMotion: reduceMotion)
        // The days still follow the fingers, as scrolling does; it is the glide after
        // they lift that Reduce Motion drops.
        guard time > 0 else { land(steps); return }
        withAnimation(.easeOut(duration: time)) { slide = CGFloat(-steps) * unit }
        Task {
            try? await Task.sleep(for: .milliseconds(Int(time * 1000) + 20))
            land(steps)
        }
    }

    /// Swaps the days and drops the offset together, unanimated, so nothing appears to move.
    private func land(_ steps: Int) {
        var now = Transaction()
        now.disablesAnimations = true
        withTransaction(now) {
            if steps != 0 { model.swipe(days: steps) }
            slide = 0
            sliding = false
        }
        settling = false
    }

    // MARK: Header

    private func header(_ col: CGFloat) -> some View {
        let cal = Calendar.current
        return HStack(spacing: 0) {
            Color.clear.frame(width: Self.gutter, height: 1)
            HStack(spacing: 0) {
                ForEach(strip.map(\.element), id: \.self) { d in dayHeader(d, col) }
            }
            .offset(x: slide + CGFloat(strip[0].offset) * col)
            .frame(width: col * CGFloat(days.count), alignment: .leading)
            .clipped()
        }
        .padding(.bottom, 6)
    }

    private func dayHeader(_ d: Date, _ col: CGFloat) -> some View {
        let cal = Calendar.current
        let today = cal.isDate(d, inSameDayAs: model.now)
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(d, format: .dateTime.weekday(.abbreviated)).foregroundStyle(today ? .primary : .secondary)
                Text("\(cal.component(.day, from: d))")
                    .foregroundStyle(today ? .white : .primary)
                    .fontWeight(today ? .semibold : .regular)
                    .frame(minWidth: 26, minHeight: 26)
                    .background { if today { Circle().fill(.red) } }
            }
            .font(.system(size: 16))
            WeatherBadge(date: d, large: true).frame(height: 18)
            precipitation(d)
        }
        .frame(width: col)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.go(to: d); model.mode = .day }
    }

    private func precipitation(_ d: Date) -> some View {
        let w = model.weather.day(d)
        let text: String = switch w?.source {
        case .forecast: w?.precipitationChance.map { $0 >= 10 ? "\($0)%" : "" } ?? ""
        case .typical: "typical"
        default: ""
        }
        return HStack(spacing: 2) {
            if w?.source == .forecast, !text.isEmpty { Image(systemName: "drop.fill").font(.system(size: 8)) }
            Text(text)
        }
        .font(.system(size: 11)).frame(height: 13)
        .foregroundStyle(w?.source == .forecast ? AnyShapeStyle(.blue) : AnyShapeStyle(.tertiary))
    }

    // MARK: All-day

    private func allDay(_ col: CGFloat) -> some View {
        let cal = Calendar.current
        let strip = strip
        let lead = -strip[0].offset
        let start = strip[0].element, end = cal.adding(days: strip.count, to: start)
        let events = model.events.visibleEvents.filter { $0.isBar && $0.start < end && $0.lastInstant >= start }
        let layout = LaneLayout.layout(events.map {
            .init(id: $0.id, first: cal.days(from: start, to: $0.start), last: cal.days(from: start, to: $0.lastInstant))
        }, columns: strip.count)
        let byID = Dictionary(events.map { ($0.id, $0) }) { a, _ in a }
        let content = CGFloat(max(1, layout.lanes)) * lane + 6

        return ScrollView(showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                Text("all-day").font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(width: Self.gutter - 8, height: lane, alignment: .trailing)
                // The part that slides, clipped so it never runs under the label.
                ZStack(alignment: .topLeading) {
                    ForEach(strip, id: \.element) { i, d in
                        Color.clear.contentShape(Rectangle())
                            .frame(width: col, height: content)
                            .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1) }
                            .onTapGesture(count: 2) { model.newEvent(from: d, to: d, allDay: true) }
                            .onTapGesture { model.highlighted = nil }
                            .offset(x: CGFloat(i) * col + slide)
                    }
                    ForEach(layout.segments, id: \.id) { s in
                        if let e = byID[s.id] {
                            BarLabel(event: e)
                                .padding(.leading, e.symbol == nil ? 6 : 3).padding(.trailing, 6)
                                .frame(width: CGFloat(s.last - s.first + 1) * col - 5, height: lane - 2, alignment: .leading)
                                .background(Color(nsColor: e.color).opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
                                .selectable(e, anchor: "\(e.id)|bar")
                                .offset(x: CGFloat(s.first - lead) * col + 3 + slide, y: CGFloat(s.lane) * lane + 2)
                        }
                    }
                }
                .frame(width: col * CGFloat(days.count), height: content, alignment: .topLeading)
                .clipped()
                .offset(x: Self.gutter)
            }
            .frame(width: Self.gutter + col * CGFloat(days.count), height: content, alignment: .topLeading)
        }
        .frame(height: min(content, lane * 5))
    }

    // MARK: Hours

    private func grid(_ col: CGFloat) -> some View {
        let cal = Calendar.current
        let height = Self.hour * 24
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { h in
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: h == 0 ? 0 : 1).padding(.leading, Self.gutter)
                        if h > 0, !nearNow(h) {
                            Text(cal.date(onDay: days[0], minute: h * 60), format: .dateTime.hour())
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                .frame(width: Self.gutter - 8, alignment: .trailing).offset(y: -7)
                        }
                    }
                    .frame(height: Self.hour, alignment: .top)
                    .id(h)
                }
            }
            // The part that slides, clipped so it never runs under the hour labels.
            ZStack(alignment: .topLeading) {
                ForEach(strip, id: \.element) { i, d in
                    Rectangle().fill(cal.isDateInWeekend(d) && days.count > 1 ? Color.primary.opacity(0.035) : .clear)
                        .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1) }
                        .frame(width: col, height: height)
                        .contentShape(Rectangle())
                        .gesture(createGesture(day: i))
                        .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { v in
                            let m = min(snap(v.location.y, to: 30, down: true), 1380)
                            create(day: i, from: m, to: m + 60)
                        })
                        .simultaneousGesture(TapGesture().onEnded { model.highlighted = nil })
                        .contextMenu {
                            Button("New Event") { model.newEvent(on: d) }
                            Button("Paste") { model.paste(on: d) }.disabled(model.clipboard == nil)
                        }
                        .offset(x: CGFloat(i) * col + slide)
                }
                ForEach(strip, id: \.element) { i, d in
                    dayEvents(d, col).offset(x: CGFloat(i) * col + slide)
                }
                if let r = newRange {
                    RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.3))
                        .frame(width: col - 6, height: y(r.to - r.from))
                        .offset(x: CGFloat(r.day) * col + 3 + slide, y: y(r.from))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: col * CGFloat(days.count), height: height, alignment: .topLeading)
            .clipped()
            .offset(x: Self.gutter)
            nowLine(col)
        }
        .frame(width: Self.gutter + col * CGFloat(days.count), height: height, alignment: .topLeading)
        .padding(.top, 8)
    }

    private func y(_ minutes: Int) -> CGFloat { CGFloat(minutes) / 60 * Self.hour }
    private func snap(_ y: CGFloat, to step: Int, down: Bool = false) -> Int {
        let v = Double(y / Self.hour * 60) / Double(step)
        return min(1440, max(0, Int(down ? v.rounded(.down) : v.rounded()) * step))
    }
    /// The hour label gives way to the red current-time label.
    private func nearNow(_ h: Int) -> Bool {
        days.contains { Calendar.current.isDate($0, inSameDayAs: model.now) } && abs(Calendar.current.minuteOfDay(model.now) - h * 60) < 14
    }

    private func createGesture(day: Int) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { v in
                let a = snap(v.startLocation.y, to: 15, down: true), b = snap(v.location.y, to: 15)
                newRange = (day, min(a, b), max(a, b, min(a, b) + 15))
            }
            .onEnded { _ in
                if let r = newRange { create(day: r.day, from: r.from, to: min(1440, r.to)) }
                newRange = nil
            }
    }

    private func create(day: Int, from: Int, to: Int) {
        let cal = Calendar.current
        // By column number, which can be outside the visible days while a swipe is under way.
        let d = cal.adding(days: day, to: days[0])
        model.newEvent(from: cal.date(onDay: d, minute: from), to: cal.date(onDay: d, minute: to))
    }

    private func dayEvents(_ day: Date, _ col: CGFloat) -> some View {
        let cal = Calendar.current
        let next = cal.adding(days: 1, to: day)
        let events = model.events.visibleEvents.filter { !$0.isBar && $0.start < next && $0.lastInstant >= day }
        let spans = Dictionary(events.map { e in
            (e.id, (from: e.start < day ? 0 : cal.minuteOfDay(e.start), to: e.end >= next ? 1440 : cal.minuteOfDay(e.end)))
        }) { a, _ in a }
        let slots = ColumnLayout.layout(events.map { .init(id: $0.id, start: spans[$0.id]!.from, end: spans[$0.id]!.to) })
        let usable = col - 6
        return ZStack(alignment: .topLeading) {
            ForEach(events) { e in
                let s = slots[e.id]!, span = spans[e.id]!
                let unit = usable / CGFloat(s.columns)
                TimedEvent(event: e, height: max(y(span.to - span.from), y(25)) - 2, width: unit * CGFloat(s.span) - 1,
                           dayWidth: days.count > 1 ? col : nil, anchor: "\(e.id)|\(day.timeIntervalSince1970)")
                    .offset(x: 3 + unit * CGFloat(s.column), y: y(span.from) + 1)
            }
        }
        .frame(width: col, height: Self.hour * 24, alignment: .topLeading)
    }

    @ViewBuilder private func nowLine(_ col: CGFloat) -> some View {
        let cal = Calendar.current
        if let i = days.firstIndex(where: { cal.isDate($0, inSameDayAs: model.now) }) {
            let top = y(cal.minuteOfDay(model.now))
            ZStack(alignment: .topLeading) {
                Text(model.now, format: .dateTime.hour().minute())
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.red).lineLimit(1)
                    .frame(width: Self.gutter - 6, alignment: .trailing).offset(y: top - 6)
                Rectangle().fill(.red.opacity(0.3)).frame(width: col * CGFloat(days.count), height: 1).offset(x: Self.gutter, y: top)
                // Today's marker moves with its column, and is left out while it would cross the hour labels.
                let x = Self.gutter + CGFloat(i) * col + slide
                if x >= Self.gutter - 1, x <= Self.gutter + col * CGFloat(days.count - 1) + 1 {
                    Rectangle().fill(.red).frame(width: col, height: 2).offset(x: x, y: top - 0.5)
                    Circle().fill(.red).frame(width: 8, height: 8).offset(x: x - 4, y: top - 3.5)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

private struct TimedEvent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    let event: CalEvent
    let height: CGFloat, width: CGFloat
    let dayWidth: CGFloat?      // nil when there is only one day to drag within
    let anchor: String
    @State private var drag: CGSize = .zero
    @State private var resize: CGFloat = 0

    var body: some View {
        let color = Color(nsColor: event.color)
        let h = max(16, height + resize)
        HStack(alignment: .top, spacing: 5) {
            Capsule().fill(color).frame(width: 3).padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(event.title).font(.system(size: 11, weight: .semibold)).lineLimit(h > 60 ? 2 : 1)
                    // Not in a sliver of a column, where it would push the title out.
                    if event.hasCall, width > 70 { CallIcon() }
                }
                if h > 34 {
                    Text(times).font(.system(size: 10)).opacity(0.85).lineLimit(1)
                }
                if h > 52, !event.location.isEmpty {
                    Text(event.location).font(.system(size: 10)).opacity(0.85).lineLimit(1)
                }
            }
            .padding(.top, 1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(event.color.eventText)
        .padding(.leading, 2)
        .frame(width: max(8, width), height: h, alignment: .topLeading)
        .background(color.opacity(0.22), in: RoundedRectangle(cornerRadius: 5))
        // An opaque base so grid lines don't show through the tint.
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
        .clipped()
        .opacity(event.lastInstant < model.now ? 0.65 : 1)
        .selectable(event, anchor: anchor)
        .gesture(moveGesture, including: event.editable ? .all : .subviews)
        .overlay(alignment: .bottom) { if event.editable { resizeHandle } }
        .offset(drag)
        .zIndex(drag == .zero && resize == 0 ? 0 : 1)
    }

    private var times: String {
        let a = event.start.addingTimeInterval(TimeInterval(minutes(drag.height) * 60))
        let b = event.end.addingTimeInterval(TimeInterval(minutes(drag.height + resize) * 60))
        return "\(a.formatted(date: .omitted, time: .shortened)) – \(b.formatted(date: .omitted, time: .shortened))"
    }

    private func minutes(_ dy: CGFloat) -> Int { Int((dy / WeekView.hour * 4).rounded()) * 15 }
    private func snapped(_ dy: CGFloat) -> CGFloat { CGFloat(minutes(dy)) / 60 * WeekView.hour }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { v in
                let days = dayWidth.map { (v.translation.width / $0).rounded() * $0 } ?? 0
                drag = CGSize(width: days, height: snapped(v.translation.height))
            }
            .onEnded { v in
                let m = minutes(v.translation.height)
                let days = dayWidth.map { Int((v.translation.width / $0).rounded()) } ?? 0
                drag = .zero
                model.move(event, days: days, startMinutes: m, endMinutes: m, undo: undo)
            }
    }

    private var resizeHandle: some View {
        Color.clear.frame(height: 6).contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { resize = snapped($0.translation.height) }
                .onEnded { v in
                    resize = 0
                    model.move(event, days: 0, startMinutes: 0, endMinutes: minutes(v.translation.height), undo: undo)
                })
    }
}

struct DayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.date, format: .dateTime.weekday(.wide)).font(.title3).foregroundStyle(.secondary).padding(.leading, 14)
            HStack(spacing: 0) {
                WeekView(days: [model.date], showsHeader: false)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        MiniMonth(month: model.date, selected: model.date, showsStepper: true) { model.go(to: $0) }
                        Divider()
                        DayWeatherPanel(date: model.date)
                    }
                    .padding(16)
                }
                .frame(width: 290)
            }
        }
    }
}

struct DayWeatherPanel: View {
    @Environment(AppModel.self) private var model
    let date: Date

    var body: some View {
        let store = model.weather
        if let w = store.day(date) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ConditionIcon(condition: w.condition, muted: w.source == .typical).font(.system(size: 38))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.condition.label).font(.title3.weight(.semibold))
                        Text("High \(store.unit.format(w.high))   Low \(store.unit.format(w.low))").foregroundStyle(.secondary)
                    }
                }
                switch w.source {
                case .typical:
                    Text("\(noForecastReason) This is typical for the date, from the last five years\(w.precipitationChance.map { "; it’s wet \($0)% of the time" } ?? "").")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .observed: Text("Recorded weather").font(.callout).foregroundStyle(.secondary)
                case .forecast:
                    if let p = w.precipitationChance { Label("\(p)% chance of precipitation", systemImage: "drop.fill").font(.callout).foregroundStyle(.secondary) }
                }
                if let rise = clock(w.sunrise), let set = clock(w.sunset) {
                    HStack(spacing: 16) { Label(rise, systemImage: "sunrise.fill"); Label(set, systemImage: "sunset.fill") }
                        .font(.callout).foregroundStyle(.secondary)
                }
                details(w, store.unit)
                let hours = store.hours(date)
                if !hours.isEmpty {
                    Divider()
                    ForEach(hours.filter { $0.hour % 2 == 0 }, id: \.hour) { h in
                        HStack {
                            Text(clock(String(format: "%02d:00", h.hour), hourOnly: true) ?? "").foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                            ConditionIcon(condition: h.condition, isDay: h.isDay).frame(width: 26)
                            Text(h.precipitationChance.flatMap { $0 >= 10 && w.source == .forecast ? "\($0)%" : nil } ?? "").font(.caption).foregroundStyle(.blue)
                            Spacer()
                            Text(store.unit.format(h.temperature)).monospacedDigit()
                        }
                        .font(.callout)
                    }
                }
            }
        } else {
            Text("No weather for this day").foregroundStyle(.secondary)
        }
    }

    /// Feels-like, wind, UV and rainfall, for the days the service gives them.
    @ViewBuilder private func details(_ w: DayWeather, _ unit: TemperatureUnit) -> some View {
        let rows: [(String, String, String)] = [
            w.feelsHigh.flatMap { hi in w.feelsLow.map { ("thermometer.medium", "Feels like", "\(unit.format(hi)) / \(unit.format($0))") } },
            w.windMax.map { ("wind", "Wind up to", unit.wind($0)) },
            w.uvIndex.map { ("sun.max", "UV index", "\(Int($0.rounded())) (\(DayWeather.uvLabel($0)))") },
            w.precipitation.flatMap { $0 > 0 ? ("drop", w.source == .observed ? "Precipitation" : "Expected precipitation", unit.amount($0)) : nil },
        ].compactMap { $0 }
        if !rows.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                ForEach(rows, id: \.1) { row in
                    GridRow {
                        Image(systemName: row.0).foregroundStyle(.secondary).frame(width: 18)
                        Text(row.1).foregroundStyle(.secondary)
                        Text(row.2).monospacedDigit().gridColumnAlignment(.trailing)
                    }
                }
            }
            .font(.callout)
        }
    }

    private var noForecastReason: String {
        if Calendar.current.days(from: model.now, to: date) > 14 { return "Too far ahead for a forecast." }
        return model.weather.status == .loading ? "Loading the forecast…" : "The forecast isn’t available right now."
    }

    /// "16:34" at the place, shown in the user's clock style.
    private func clock(_ hhmm: String?, hourOnly: Bool = false) -> String? {
        guard let p = hhmm?.split(separator: ":").compactMap({ Int($0) }), p.count == 2,
              let d = Calendar.current.date(bySettingHour: p[0], minute: p[1], second: 0, of: Calendar.current.startOfDay(for: date)) else { return nil }
        return hourOnly ? d.formatted(.dateTime.hour()) : d.formatted(date: .omitted, time: .shortened)
    }
}

/// Watches two-finger sideways swipes over its area. A trackpad swipe is reported as it
/// moves (`onSlide`, in points) and when the fingers lift (`onSettle`: how many columns
/// of width `unit` to move on, positive for later, 0 to stay). A device without gestures,
/// such as a tilting mouse wheel, just reports a page step (`onStep`). Everything else, vertical scrolling
/// included, still reaches the views underneath.
struct SwipeCatcher: NSViewRepresentable {
    let unit: CGFloat
    let limit: CGFloat
    let onStep: (Int) -> Void
    let onSlide: (CGFloat) -> Void
    let onSettle: (Int) -> Void

    final class Catcher: NSView {
        var unit: CGFloat = 1
        var limit: CGFloat = 1
        var onStep: ((Int) -> Void)?
        var onSlide: ((CGFloat) -> Void)?
        var onSettle: ((Int) -> Void)?
        private var monitor: Any?
        private var wheel = SwipeTracker()
        private var pages = PageSlide()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                guard let self, e.window === self.window, self.window?.attachedSheet == nil,
                      self.bounds.contains(self.convert(e.locationInWindow, from: nil)) else { return e }
                let phase: SwipeTracker.Phase =
                    !e.momentumPhase.isEmpty ? .momentum
                    : e.phase.contains(.began) || e.phase.contains(.mayBegin) ? .began
                    : e.phase.contains(.ended) || e.phase.contains(.cancelled) ? .ended
                    : e.phase.contains(.changed) ? .changed : .none
                if phase == .none {
                    // A mouse wheel reports lines rather than points.
                    let scale: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 20
                    let step = self.wheel.feed(dx: e.scrollingDeltaX * scale, dy: e.scrollingDeltaY * scale,
                                               phase: phase, time: e.timestamp)
                    if step != 0 { self.onStep?(step) }
                    return e
                }
                switch self.pages.feed(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY, phase: phase, time: e.timestamp,
                                        unit: self.unit, limit: self.limit) {
                case .ignore: return e
                case .consume: return nil
                case .slide(let v): self.onSlide?(v); return nil
                case .settle(let steps): self.onSettle?(steps); return nil
                }
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) {
        v.unit = unit
        v.limit = limit
        v.onStep = onStep; v.onSlide = onSlide; v.onSettle = onSettle
    }
    static func dismantleNSView(_ v: Catcher, coordinator: ()) { v.removeFromSuperview() }
}
