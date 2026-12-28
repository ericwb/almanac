import SwiftUI

/// A magnifying glass that widens into a search field, as in Calendar, and
/// closes again when the user clicks elsewhere.
struct SearchControl: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    /// 0 is just the button, 1 the whole field.
    @State private var openness = 0.0

    private static let closed = 36.0, open = 220.0, duration = 0.4

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            Button { model.isSearching ? (focused = true) : model.startSearch() } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(model.isSearching ? .secondary : .primary)
                    .frame(width: 20, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search")
            .help("Search events")
            if model.isSearching || openness > 0 {
                HStack(spacing: 4) {
                    TextField("Search", text: $model.searchText)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onExitCommand { model.endSearch() }
                        // The field can only take focus once it is in the toolbar.
                        .onAppear { DispatchQueue.main.async { focused = true } }
                    if !model.searchText.isEmpty {
                        Button("Clear Search", systemImage: "xmark.circle.fill") { model.endSearch() }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                // Full size throughout: the widening edge uncovers it.
                .frame(width: Self.open - 42)
                .opacity(openness)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: Self.closed + (Self.open - Self.closed) * openness, alignment: .leading)
        .clipped()
        .background(SearchRegion { if model.isSearching { model.endSearch() } })
        .onChange(of: focused) { _, now in
            if !now, model.isSearching, model.searchText.isEmpty { model.endSearch() }
        }
        .task(id: model.isSearching) { await slide(to: model.isSearching ? 1 : 0) }
    }

    /// Steps the width by hand. The toolbar resizes its glass background to the final
    /// size at once if this is left to a SwiftUI animation.
    private func slide(to target: Double) async {
        let from = openness, began = Date.now
        while !reduceMotion, from != target {
            let t = Date.now.timeIntervalSince(began) / Self.duration
            if t >= 1 { break }
            openness = from + (target - from) * t * t * (3 - 2 * t)
            try? await Task.sleep(for: .milliseconds(8))
            if Task.isCancelled { return }      // reversed part-way; the new slide carries on from here
        }
        openness = target
    }
}

/// Marks an area as part of search. The one given `onClickAway` calls it after a
/// click that began outside every marked area. SwiftUI doesn't move focus when
/// the calendar itself is clicked, so focus alone can't tell.
struct SearchRegion: NSViewRepresentable {
    var onClickAway: (() -> Void)?

    final class Region: NSView {
        private static let all = NSHashTable<Region>.weakObjects()
        var onClickAway: (() -> Void)?
        private var monitor: Any?
        private var beganOutside = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            Self.all.remove(self)
            guard window != nil else { return }
            Self.all.add(self)
            guard onClickAway != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] e in
                self?.handle(e)
                return e
            }
        }

        static func contains(_ e: NSEvent) -> Bool {
            all.allObjects.contains { $0.window === e.window && $0.bounds.contains($0.convert(e.locationInWindow, from: nil)) }
        }

        func handle(_ e: NSEvent) {
            if e.type == .leftMouseDown {
                // Popovers and sheets don't count as clicking elsewhere.
                beganOutside = e.window?.parent == nil && e.window?.sheetParent == nil && !Self.contains(e)
            } else if beganOutside {
                beganOutside = false
                // After the click has been delivered: closing the results moves the calendar.
                DispatchQueue.main.async { [weak self] in self?.onClickAway?() }
            }
        }
    }

    func makeNSView(context: Context) -> Region {
        let v = Region()
        v.onClickAway = onClickAway
        return v
    }
    func updateNSView(_ v: Region, context: Context) { v.onClickAway = onClickAway }
}
