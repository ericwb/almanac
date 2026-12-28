import Foundation

/// Side-by-side placement of overlapping events in one day column.
public enum ColumnLayout {
    public struct Item {
        public let id: String, start: Int, end: Int
        public init(id: String, start: Int, end: Int) { self.id = id; self.start = start; self.end = end }
    }
    public struct Slot: Equatable {
        public let column: Int, span: Int, columns: Int
    }

    /// `minimum` is the shortest length an event is drawn at; anything that would
    /// visually overlap at that size is treated as overlapping.
    public static func layout(_ items: [Item], minimum: Int = 25) -> [String: Slot] {
        let sorted = items
            .map { Item(id: $0.id, start: $0.start, end: max($0.end, $0.start + minimum)) }
            .sorted { ($0.start, -$0.end, $0.id) < ($1.start, -$1.end, $1.id) }
        var result: [String: Slot] = [:]
        var cluster: [(item: Item, column: Int)] = []
        var clusterEnd = Int.min

        func flush() {
            let columns = (cluster.map(\.column).max() ?? 0) + 1
            for (item, column) in cluster {
                // Widen into free columns to the right.
                var span = 1
                while column + span < columns, !cluster.contains(where: {
                    $0.column == column + span && $0.item.start < item.end && item.start < $0.item.end
                }) { span += 1 }
                result[item.id] = Slot(column: column, span: span, columns: columns)
            }
            cluster = []
        }

        for item in sorted {
            if item.start >= clusterEnd { flush(); clusterEnd = item.end }
            var column = 0
            while cluster.contains(where: { $0.column == column && $0.item.end > item.start }) { column += 1 }
            cluster.append((item, column))
            clusterEnd = max(clusterEnd, item.end)
        }
        flush()
        return result
    }
}

/// Stacked placement of events across the seven days of a week row.
public enum LaneLayout {
    public struct Item {
        public let id: String
        /// Day offsets from the start of the row; may run outside 0..<columns.
        public let first: Int, last: Int
        public init(id: String, first: Int, last: Int) { self.id = id; self.first = first; self.last = last }
    }
    public struct Segment: Equatable {
        public let id: String
        public let first: Int, last: Int, lane: Int
        public let continuesBefore: Bool, continuesAfter: Bool
    }
    public struct Result: Equatable {
        public var segments: [Segment]
        /// Per column, how many events did not fit.
        public var hidden: [Int]
        public var lanes: Int
    }

    /// Items are placed in the order given. With a `capacity`, columns that
    /// overflow give up their last lane for a "3 more…" label.
    public static func layout(_ items: [Item], columns: Int = 7, capacity: Int? = nil) -> Result {
        var occupied: [Set<Int>] = Array(repeating: [], count: columns)
        var all: [Segment] = []
        for item in items where item.last >= 0 && item.first < columns && item.last >= item.first {
            let first = max(0, item.first), last = min(columns - 1, item.last)
            var lane = 0
            while (first...last).contains(where: { occupied[$0].contains(lane) }) { lane += 1 }
            for c in first...last { occupied[c].insert(lane) }
            all.append(Segment(id: item.id, first: first, last: last, lane: lane,
                               continuesBefore: item.first < 0, continuesAfter: item.last >= columns))
        }
        let lanes = (all.map(\.lane).max() ?? -1) + 1
        var hidden = Array(repeating: 0, count: columns)
        guard let capacity, lanes > capacity else {
            return Result(segments: all, hidden: hidden, lanes: lanes)
        }
        for s in all where s.lane >= capacity { for c in s.first...s.last { hidden[c] += 1 } }
        var shown = all.filter { $0.lane < capacity }
        let displaced = shown.filter { s in
            s.lane == capacity - 1 && (s.first...s.last).contains { hidden[$0] > 0 }
        }
        for s in displaced { for c in s.first...s.last { hidden[c] += 1 } }
        shown.removeAll { displaced.contains($0) }
        return Result(segments: shown, hidden: hidden, lanes: capacity)
    }
}
