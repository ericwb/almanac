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
/// settle on a whole number of steps. A step is one day's width in the Week view and the
/// full width in the Day view. As in Calendar, a slow swipe in the Week view goes day by
/// day, resting on whichever day the fingers left it at, and a quick one goes a week.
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
    /// Recent sideways speed, in points per second, to tell a quick swipe from a slow drag.
    private var speed = 0.0
    private var last = 0.0
    private var swallowMomentum = false

    public init() {}

    /// `unit` is the width of one step and `limit` the furthest one swipe may move, both in
    /// points; `time` is when the event happened, in seconds.
    public mutating func feed(dx: Double, dy: Double, phase: SwipeTracker.Phase, time: TimeInterval,
                              unit: Double, limit: Double) -> Outcome {
        switch phase {
        case .none:
            return .ignore
        case .momentum:
            // The glide after a sideways swipe would otherwise scroll the hours.
            return swallowMomentum ? .consume : .ignore
        case .began:
            axis = .undecided
            x = 0; y = 0; offset = 0; speed = 0
            last = time
            swallowMomentum = false
            return move(dx, dy, time, limit)
        case .changed:
            return move(dx, dy, time, limit)
        case .ended:
            guard axis == .sideways else { axis = .undecided; return .ignore }
            axis = .undecided
            swallowMomentum = true
            guard unit > 0 else { return .settle(steps: 0) }
            // The most one swipe moves: a week in the Week view, one page in the Day view.
            let full = max(1, Int((limit / unit).rounded()))
            let moving = offset != 0 && (speed < 0) == (offset < 0)
            // A quick swipe, still travelling fast as the fingers lift, goes the whole way:
            // a week on or back.
            if moving, abs(speed) >= (full == 1 ? Self.brisk : Self.quick) {
                return .settle(steps: offset < 0 ? full : -full)
            }
            // A slow one stays where the fingers left it, on the nearest day. (A single
            // page turns once it is a good third of the way across.)
            var steps = min(Int((abs(offset) / unit + (full == 1 ? 0.65 : 0.5)).rounded(.down)), full)
            // A brisk nudge that didn't get that far still moves a day.
            if steps == 0, moving, abs(speed) >= Self.brisk { steps = 1 }
            return .settle(steps: offset < 0 ? steps : -steps)
        }
    }

    /// Speeds as the fingers lift, in points per second, averaged over the last few events.
    /// A deliberate drag is a few hundred; a flick is well over a thousand. These are
    /// judgements about feel, and the first thing to adjust if it is off.
    static let brisk = 300.0, quick = 1200.0

    /// How long the columns take to glide into place once the fingers lift, in seconds.
    /// A week's jump has further to go than a day's, so it gets a little longer. With
    /// Reduce Motion there is no glide: the days are simply the new ones.
    public static func glide(steps: Int, reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : abs(steps) > 1 ? 0.3 : 0.2
    }

    private mutating func move(_ dx: Double, _ dy: Double, _ time: TimeInterval, _ limit: Double) -> Outcome {
        // Per second, so it means the same whatever rate the trackpad reports at. An
        // event with no usable gap before it is treated as one frame on.
        let gap = time - last
        let rate = dx / (gap > 0.001 && gap < 0.1 ? gap : 1.0 / 60)
        last = time
        switch axis {
        case .vertical:
            return .ignore
        case .undecided:
            x += dx; y += dy
            if abs(x) >= 6, abs(x) > 1.5 * abs(y) {
                axis = .sideways
                offset = clamp(x, limit)
                speed = rate
                return .slide(offset)
            }
            if abs(y) >= 6 { axis = .vertical }
            return .ignore
        case .sideways:
            offset = clamp(offset + dx, limit)
            speed = 0.6 * speed + 0.4 * rate
            return .slide(offset)
        }
    }

    private func clamp(_ v: Double, _ limit: Double) -> Double { min(max(v, -limit), limit) }
}
