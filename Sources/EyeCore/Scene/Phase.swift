/// One integrated angle, kept wrapped into [0, 2 pi).
///
/// A moving quantity (a wobble layer turning, say) keeps a phase and adds its rate times the step
/// each frame. A change of rate then changes only how fast the phase moves, and nothing jumps;
/// multiplying the time by a speed that changes would jump, since the whole elapsed time would be
/// scaled by the new speed at once.
///
/// The angle is kept wrapped, and in a `Double`, so that it keeps its precision however long the
/// app runs. `radians` narrows it to `Float` for the scene.
public struct Phase: Sendable, Equatable {
    /// One whole turn, in radians.
    private static let turn = 2 * Double.pi

    /// The angle, in radians, always in [0, 2 pi).
    public private(set) var angle: Double

    /// A phase at `angle`, in radians, wrapped into [0, 2 pi). An angle that is not finite gives 0.
    public init(angle: Double = 0) {
        self.angle = angle.isFinite ? Self.wrapped(angle) : 0
    }

    /// Moves the phase on by `rate` times `dt`: `rate` is in radians per second, and may be
    /// negative, and `dt` is in seconds. If either, or their product, is not finite, nothing
    /// changes.
    public mutating func advance(rate: Double, by dt: Double) {
        let change = rate * dt
        guard rate.isFinite, dt.isFinite, change.isFinite else {
            return
        }
        let sum = angle + change
        guard sum.isFinite else {
            return
        }
        angle = Self.wrapped(sum)
    }

    /// The angle, in radians, narrowed to `Float`: always 0 or more and, widened back to `Double`,
    /// less than 2 pi. An angle just under 2 pi that would round up to it reads as 0, which is the
    /// same point on the circle.
    public var radians: Float {
        let narrowed = Float(angle)
        return Double(narrowed) < Self.turn ? narrowed : 0
    }

    /// A finite `angle` wrapped into [0, 2 pi).
    private static func wrapped(_ angle: Double) -> Double {
        // The remainder is exact, and lies strictly between -2 pi and 2 pi.
        var wrapped = angle.truncatingRemainder(dividingBy: turn)
        if wrapped < 0 {
            wrapped += turn
        }
        // A tiny negative remainder plus 2 pi can round up to 2 pi; that is 0 on the circle. A
        // negative zero is made plain 0 too.
        if wrapped >= turn || wrapped == 0 {
            wrapped = 0
        }
        return wrapped
    }
}
