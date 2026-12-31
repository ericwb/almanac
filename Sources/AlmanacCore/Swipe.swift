import Foundation

/// Turns the stream of scroll movement from a two-finger sideways swipe into single
/// steps: one swipe moves one page, however far or fast the fingers travel.
public struct SwipeTracker {
    public enum Phase: Sendable {
        /// Fingers touched down, are moving, or lifted.
        case began, changed, ended
        /// The glide the system adds after the fingers lift.
        case momentum
        /// A device without gestures, such as a tilting mouse wheel.
        case none
    }

    /// Sideways travel, in points, that counts as a swipe.
    public var threshold: Double
    private var x = 0.0, y = 0.0
    private var fired = false
    private var last = -Double.infinity

    public init(threshold: Double = 50) { self.threshold = threshold }

    /// Feed each scroll event. Returns 1 to go forward, -1 to go back, 0 for nothing yet.
    /// `dx` is negative when the content should move left, which shows what comes next.
    public mutating func feed(dx: Double, dy: Double, phase: Phase, time: TimeInterval) -> Int {
        switch phase {
        case .momentum:
            return 0
        case .began:
            reset()
        case .ended:
            reset()
            return 0
        case .none:
            // No gesture to mark the start and end, so a pause separates one from the next.
            if time - last > 0.4 { reset() }
        case .changed:
            break
        }
        last = time
        x += dx
        y += dy
        // Mostly sideways: a vertical scroll that drifts doesn't turn the page.
        guard !fired, abs(x) >= threshold, abs(x) > 2 * abs(y) else { return 0 }
        fired = true
        return x < 0 ? 1 : -1
    }

    private mutating func reset() {
        x = 0; y = 0; fired = false
    }
}

/// Follows a two-finger swipe so a row of days can move with the fingers and then
/// settle on a whole number of steps. A step is one day's width in the Week view (so a
/// swipe can come to rest on any day) and the full width in the Day view.
public struct PageSlide {
    public enum Outcome: Equatable, Sendable {
        /// Not a sideways swipe: leave the event for whatever else wants it.
        case ignore
        /// Part of a sideways swipe with nothing new to show.
        case consume
        /// Show the days moved this many points (negative is towards later days).
        case slide(Double)
        /// The fingers lifted: come to rest this many steps on (positive is later, 0 is back
        /// where it started).
        case settle(steps: Int)
    }

    private enum Axis { case undecided, sideways, vertical }
    private var axis = Axis.undecided
    private var x = 0.0, y = 0.0
    private var offset = 0.0
    /// Recent sideways speed, in points per event, to tell a flick from a slow drag.
    private var speed = 0.0
    private var swallowMomentum = false

    public init() {}

    /// `unit` is the width of one step and `limit` the furthest one swipe may move, both in points.
    public mutating func feed(dx: Double, dy: Double, phase: SwipeTracker.Phase, unit: Double, limit: Double) -> Outcome {
        switch phase {
        case .none:
            return .ignore
        case .momentum:
            // The glide after a sideways swipe would otherwise scroll the hours.
            return swallowMomentum ? .consume : .ignore
        case .began:
            axis = .undecided
            x = 0; y = 0; offset = 0; speed = 0
            swallowMomentum = false
            return move(dx, dy, limit)
        case .changed:
            return move(dx, dy, limit)
        case .ended:
            guard axis == .sideways else { axis = .undecided; return .ignore }
            axis = .undecided
            swallowMomentum = true
            guard unit > 0 else { return .settle(steps: 0) }
            // A swipe still moving when the fingers lift carries on a little.
            let projected = offset + speed * 10
            // A step counts once it is a good third of the way across.
            var steps = Int((abs(projected) / unit + 0.65).rounded(.down))
            var later = projected < 0
            // A quick flick always moves at least one step, however wide a step is.
            if steps == 0, abs(speed) >= 4, offset != 0, (speed < 0) == (offset < 0) {
                steps = 1
                later = offset < 0
            }
            steps = min(steps, max(1, Int((limit / unit).rounded())))
            return .settle(steps: later ? steps : -steps)
        }
    }

    private mutating func move(_ dx: Double, _ dy: Double, _ limit: Double) -> Outcome {
        switch axis {
        case .vertical:
            return .ignore
        case .undecided:
            x += dx; y += dy
            if abs(x) >= 6, abs(x) > 1.5 * abs(y) {
                axis = .sideways
                offset = clamp(x, limit)
                speed = dx
                return .slide(offset)
            }
            if abs(y) >= 6 { axis = .vertical }
            return .ignore
        case .sideways:
            offset = clamp(offset + dx, limit)
            speed = 0.6 * speed + 0.4 * dx
            return .slide(offset)
        }
    }

    private func clamp(_ v: Double, _ limit: Double) -> Double { min(max(v, -limit), limit) }
}
