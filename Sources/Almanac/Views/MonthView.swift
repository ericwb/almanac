import AlmanacCore
import SwiftUI

struct MonthView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var settle: Task<Void, Never>?
    static let rows = 6

    var body: some View {
        let cal = Calendar.current
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(cal.shortWeekdaySymbols[(cal.firstWeekday - 1 + i) % 7])
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 8)
                }
            }
            .padding(.bottom, 4)
            GeometryReader { geo in
                let size = CGSize(width: geo.size.width / 7, height: geo.size.height / CGFloat(Self.rows))
                // One spare row above and below for scrolling.
                ZStack(alignment: .topLeading) {
                    ForEach((-1...Self.rows).map { cal.adding(days: $0 * 7, to: model.topWeek) }, id: \.self) { week in
                        let row = cal.days(from: model.topWeek, to: week) / 7
                        MonthWeek(start: week, cell: size)
                            .frame(width: geo.size.width, height: size.height, alignment: .topLeading)
                            .offset(y: CGFloat(row) * size.height + offset)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .clipped()
                .background(ScrollCatcher { dy in scroll(dy, rowHeight: size.height) })
            }
        }
    }

    private func scroll(_ dy: CGFloat, rowHeight: CGFloat) {
        guard rowHeight > 0 else { return }
        if model.selection != nil { model.selection = nil }
        offset += dy
        while offset >= rowHeight { model.scrollMonth(weeks: -1); offset -= rowHeight }
        while offset <= -rowHeight { model.scrollMonth(weeks: 1); offset += rowHeight }
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            // The rows follow the scroll either way; Reduce Motion drops the glide onto a row.
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                if offset > rowHeight / 2 { model.scrollMonth(weeks: -1); offset -= rowHeight }
                if offset < -rowHeight / 2 { model.scrollMonth(weeks: 1); offset += rowHeight }
                offset = 0
            }
        }
    }
}

private struct MonthWeek: View {
    @Environment(AppModel.self) private var model
    let start: Date
    let cell: CGSize
    private let header: CGFloat = 26, line: CGFloat = 18

    var body: some View {
        let cal = Calendar.current
        let days = cal.week(startingAt: start)
        let end = cal.adding(days: 7, to: start)
        let events = model.events.visibleEvents.filter { $0.start < end && $0.lastInstant >= start }
        let byID = Dictionary(events.map { ($0.id, $0) }) { a, _ in a }
        let layout = LaneLayout.layout(events.map { e in
            let first = cal.days(from: start, to: e.start)
            return .init(id: e.id, first: first, last: e.isBar ? cal.days(from: start, to: e.lastInstant) : first)
        }, capacity: max(1, Int((cell.height - header) / line)))

        ZStack(alignment: .topLeading) {
            ForEach(Array(days.enumerated()), id: \.element) { i, day in
                dayCell(day).frame(width: cell.width, height: cell.height).offset(x: CGFloat(i) * cell.width)
                if layout.hidden[i] > 0 {
                    Button("\(layout.hidden[i]) more…") { model.go(to: day); model.mode = .day }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                        .frame(width: cell.width - 14, height: line - 1, alignment: .leading)
                        .offset(x: CGFloat(i) * cell.width + 8, y: header + CGFloat(layout.lanes - 1) * line)
                }
            }
            ForEach(layout.segments, id: \.id) { s in
                if let e = byID[s.id] {
                    MonthEvent(event: e, segment: s, cell: cell, faded: e.lastInstant < model.now && !e.isBar)
                        .frame(width: CGFloat(s.last - s.first + 1) * cell.width - 6, height: line - 2)
                        .selectable(e, anchor: "\(e.id)|\(start.timeIntervalSince1970)")
                        .modifier(MonthDrag(event: e, cell: cell))
                        .offset(x: CGFloat(s.first) * cell.width + 3, y: header + CGFloat(s.lane) * line)
                }
            }
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let cal = Calendar.current
        let today = cal.isDate(day, inSameDayAs: model.now)
        let inMonth = cal.isDate(day, equalTo: model.date, toGranularity: .month)
        let number = cal.component(.day, from: day)
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                WeatherBadge(date: day, dimmed: !inMonth)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    if number == 1 { Text(day, format: .dateTime.month(.abbreviated)) }
                    Text("\(number)")
                        .foregroundStyle(today ? AnyShapeStyle(.white) : AnyShapeStyle(.foreground))
                        .fontWeight(today ? .semibold : .regular)
                        .frame(minWidth: 22, minHeight: 22)
                        .background { if today { Circle().fill(.red) } }
                }
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(inMonth ? .primary : .tertiary)
                .fixedSize()
                .layoutPriority(1)
            }
            .padding(.leading, 7).padding(.trailing, 4).padding(.top, 2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cal.isDateInWeekend(day) ? Color.primary.opacity(0.035) : .clear)
        .overlay(alignment: .top) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1) }
        .overlay(alignment: .trailing) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.newEvent(on: day) }
        .onTapGesture { model.highlighted = nil }
        .contextMenu {
            Button("New Event") { model.newEvent(on: day) }
            Button("Paste") { model.paste(on: day) }.disabled(model.clipboard == nil)
        }
    }
}

private struct MonthEvent: View {
    let event: CalEvent
    let segment: LaneLayout.Segment
    let cell: CGSize
    let faded: Bool

    var body: some View {
        let color = Color(nsColor: event.color)
        if event.isBar {
            BarLabel(event: event)
                .padding(.leading, event.symbol == nil ? 5 : 3).padding(.trailing, 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(color.opacity(0.25), in: UnevenRoundedRectangle(
                    topLeadingRadius: segment.continuesBefore ? 0 : 4, bottomLeadingRadius: segment.continuesBefore ? 0 : 4,
                    bottomTrailingRadius: segment.continuesAfter ? 0 : 4, topTrailingRadius: segment.continuesAfter ? 0 : 4))
        } else {
            HStack(spacing: 4) {
                Capsule().fill(color).frame(width: 3).padding(.vertical, 2)
                if event.hasCall {
                    // The icon only where the whole title still fits beside it.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            Text(event.title).lineLimit(1).fixedSize()
                            CallIcon().foregroundStyle(.secondary)
                        }
                        Text(event.title).lineLimit(1)
                    }
                } else {
                    Text(event.title).lineLimit(1)
                }
                Spacer(minLength: 2)
                if cell.width > 125 {
                    Text(event.start, format: .dateTime.hour().minute()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 4)
            .opacity(faded ? 0.6 : 1)
        }
    }
}

/// Drag an event to another day of the month grid.
private struct MonthDrag: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    let event: CalEvent
    let cell: CGSize
    @State private var drag: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .opacity(drag == .zero ? 1 : 0.7)
            .offset(drag)
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .onChanged { drag = $0.translation }
                .onEnded { v in
                    drag = .zero
                    let days = Int((v.translation.width / cell.width).rounded()) + 7 * Int((v.translation.height / cell.height).rounded())
                    model.move(event, days: days, startMinutes: 0, endMinutes: 0, undo: undo)
                }, including: event.editable ? .all : .subviews)
    }
}

/// Receives scroll-wheel movement over its area; SwiftUI has no equivalent.
struct ScrollCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    final class Catcher: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                guard let self, e.window === self.window, self.window?.attachedSheet == nil,
                      self.bounds.contains(self.convert(e.locationInWindow, from: nil)) else { return e }
                // A mouse wheel reports lines rather than points.
                self.onScroll?(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 20)
                return nil
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.onScroll = onScroll }
    static func dismantleNSView(_ v: Catcher, coordinator: ()) { v.removeFromSuperview() }
}
