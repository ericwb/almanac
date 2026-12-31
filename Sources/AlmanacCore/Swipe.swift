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
