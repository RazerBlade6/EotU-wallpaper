/// Turns the display link's timestamps into the steps the scene is moved on by.
///
/// Each display asks for the scene at its own timestamps, in seconds. The clock keeps the latest
/// timestamp the scene has been advanced to, and returns how far to move the scene on for a new
/// one: a timestamp it has already reached gives no step, so a second display asking for the same
/// instant, or an earlier one, reuses the scene and time never runs backwards. A step is never
/// longer than `maximumStep`, so a gap (a hidden display, a stall) never makes the scene jump; the
/// rest of the gap is dropped, not caught up.
public struct SceneClock: Sendable, Equatable {
    /// The longest step, in seconds.
    public static let maximumStep = 1.0 / 20

    /// The latest timestamp the scene has been advanced to, in seconds; `nil` before the first call
    /// to `advance(to:)`.
    public private(set) var time: Double?
    /// The scene's own time, in seconds: the sum of every step returned. Unlike the timestamps, it
    /// never jumps over a gap.
    public private(set) var elapsed: Double = 0

    public init() {}

    /// Moves the clock on to `timestamp`, in seconds, and returns the step, in seconds, to move the
    /// scene on by.
    ///
    /// The first timestamp only starts the clock, and gives a step of 0. A timestamp no later than
    /// `time`, or one that is not finite, gives a step of 0 and changes nothing. A later timestamp
    /// gives the time since `time`, at most `maximumStep`. There is no smallest step: two
    /// timestamps a few microseconds apart give a tiny one.
    @discardableResult
    public mutating func advance(to timestamp: Double) -> Double {
        guard timestamp.isFinite else {
            return 0
        }
        guard let time else {
            self.time = timestamp
            return 0
        }
        guard timestamp > time else {
            return 0
        }
        let step = min(timestamp - time, Self.maximumStep)
        self.time = timestamp
        elapsed += step
        return step
    }
}
