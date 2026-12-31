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

/// Follows a two-finger swipe so a page of days can move with the fingers and then
/// settle: on the next or previous page if the swipe went far enough or was a flick,
/// otherwise back where it started.
public struct PageSlide {
    public enum Outcome: Equatable, Sendable {
        /// Not a sideways swipe: leave the event for whatever else wants it.
        case ignore
        /// Part of a sideways swipe with nothing new to show.
        case consume
        /// Show the pages moved this many points (negative is towards the next page).
        case slide(Double)
        /// The fingers lifted: finish on the next page (1), the previous one (-1) or this one (0).
        case settle(page: Int)
    }

    private enum Axis { case undecided, sideways, vertical }
    private var axis = Axis.undecided
    private var x = 0.0, y = 0.0
    private var offset = 0.0
    /// Recent sideways speed, in points per event, to tell a flick from a slow drag.
    private var speed = 0.0
    private var swallowMomentum = false

    public init() {}

    public mutating func feed(dx: Double, dy: Double, phase: SwipeTracker.Phase, pageWidth: Double) -> Outcome {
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
            return move(dx, dy, pageWidth)
        case .changed:
            return move(dx, dy, pageWidth)
        case .ended:
            guard axis == .sideways else { axis = .undecided; return .ignore }
            axis = .undecided
            swallowMomentum = true
            let flick = abs(speed) >= 4 && (speed < 0) == (offset < 0)
            let far = abs(offset) >= pageWidth * 0.35
            guard offset != 0, flick || far else { return .settle(page: 0) }
            return .settle(page: offset < 0 ? 1 : -1)
        }
    }

    private mutating func move(_ dx: Double, _ dy: Double, _ pageWidth: Double) -> Outcome {
        switch axis {
        case .vertical:
            return .ignore
        case .undecided:
            x += dx; y += dy
            if abs(x) >= 6, abs(x) > 1.5 * abs(y) {
                axis = .sideways
                offset = clamp(x, pageWidth)
                speed = dx
                return .slide(offset)
            }
            if abs(y) >= 6 { axis = .vertical }
            return .ignore
        case .sideways:
            offset = clamp(offset + dx, pageWidth)
            speed = 0.6 * speed + 0.4 * dx
            return .slide(offset)
        }
    }

    /// Never more than one page either way.
    private func clamp(_ v: Double, _ pageWidth: Double) -> Double { min(max(v, -pageWidth), pageWidth) }
}
