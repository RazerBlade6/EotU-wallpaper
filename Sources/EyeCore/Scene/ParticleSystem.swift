import Foundation

/// How the sparks are born, move, look and die. The defaults are the sparks' look. All but `reach` are
/// tuning values: `Tuning.particleSettings` makes the settings from a tuning, and `Tuning.defaults`
/// gives these defaults.
public struct ParticleSettings: Sendable, Equatable {
    /// The radius of the ring the sparks are born on, in scene units: just outside the eye's hole at
    /// its rest size.
    public var birthRadius: Float
    /// How far a spark's direction may be from straight outward at its birth, in radians.
    public var angularJitter: Float
    /// Each spark's own share of the flow speed, drawn from this range at its birth.
    public var speedRange: ClosedRange<Float>
    /// Each spark's size, in scene units, drawn from this range at its birth.
    public var sizeRange: ClosedRange<Float>
    /// Each spark's base brightness, drawn from this range at its birth.
    public var brightnessRange: ClosedRange<Float>
    /// The distance a spark travels, in scene units, over which it fades in, so it never appears at
    /// full brightness from nothing.
    public var fadeInDistance: Float
    /// The distance from the centre, in scene units, at which a spark dies, so that sparks leave the
    /// screen before they go. The default is beyond the furthest corner of a 16:9 display; the app
    /// sets it from the connected displays, with `reach(coveringDisplaySizes:)`.
    public var reach: Float
    /// The share of `reach` at which a spark starts to fade out, so that it has faded away by the time
    /// it dies.
    public var fadeOutStart: Float
    /// A spark's streak is as long as the spark travels in this time, in seconds, so faster sparks
    /// draw longer streaks.
    public var streakTime: Float

    public init(
        birthRadius: Float = 0.085,
        angularJitter: Float = 0.2,
        speedRange: ClosedRange<Float> = 0.6 ... 1.4,
        sizeRange: ClosedRange<Float> = 0.0015 ... 0.0035,
        brightnessRange: ClosedRange<Float> = 0.35 ... 1,
        fadeInDistance: Float = 0.05,
        reach: Float = 2.1,
        fadeOutStart: Float = 0.75,
        streakTime: Float = 0.03
    ) {
        self.birthRadius = birthRadius
        self.angularJitter = angularJitter
        self.speedRange = speedRange
        self.sizeRange = sizeRange
        self.brightnessRange = brightnessRange
        self.fadeInDistance = fadeInDistance
        self.reach = reach
        self.fadeOutStart = fadeOutStart
        self.streakTime = streakTime
    }

    /// How far beyond the furthest corner of a display the sparks reach, as a multiple of that
    /// corner's distance.
    public static let reachMargin: Float = 1.03

    /// The reach that takes the sparks past the furthest corner of every display of `sizes`, each a
    /// width and a height in any one unit.
    ///
    /// The scene's unit is half the display's shorter side and the eye is at its centre, so the
    /// furthest corner is `sqrt(1 + a * a)` scene units away, with `a` the longer side over the
    /// shorter. The result is the furthest of these times `reachMargin`. A size whose components are
    /// not both finite and above 0 is left out; with none left, the result is the default reach.
    public static func reach(coveringDisplaySizes sizes: [SIMD2<Double>]) -> Float {
        var furthest: Double?
        for size in sizes {
            guard size.x.isFinite, size.y.isFinite, size.x > 0, size.y > 0 else { continue }
            let aspect = max(size.x, size.y) / min(size.x, size.y)
            let corner = (1 + aspect * aspect).squareRoot()
            furthest = max(furthest ?? corner, corner)
        }
        guard let furthest else {
            return ParticleSettings().reach
        }
        return Float(furthest * Double(reachMargin))
    }
}

/// The sparks that fly outward from around the eye's hole, simulated on the CPU.
///
/// Every spark is born on a ring about the centre, heading outward, and moves in a straight line at
/// its own share of a flow speed that the caller sets each step, until it is `reach` from the centre.
/// The random values come from a `SeededGenerator` in a fixed order, so the same seed and the same
/// calls give the same sparks, on every machine.
///
/// The sparks are held as one array per quantity rather than one array of structs: each step runs
/// along a few of them at a time, and the renderer's own `Spark`s are made only when asked for. There
/// are never more than `capacity` sparks, itself no more than `hardCap`, so the cost of a frame has a
/// bound however much is asked for.
public struct ParticleSystem: Sendable, Equatable {
    /// The most sparks any system holds, and the most the renderer draws.
    public static let hardCap = 4096

    /// How the sparks are born, move, look and die. A change applies to the sparks already alive too.
    public var settings: ParticleSettings
    /// The most sparks this system holds, between 0 and `hardCap`.
    public let capacity: Int

    private var generator: SeededGenerator
    /// The share of a spark not yet emitted, carried from step to step so that the rate is kept
    /// however short the steps are.
    private var pending: Float = 0
    /// The flow speed of the last `advance`, which sets the streaks' length.
    private var flowSpeed: Float = 0

    private var positionX: [Float] = []
    private var positionY: [Float] = []
    private var directionX: [Float] = []
    private var directionY: [Float] = []
    private var speedShare: [Float] = []
    private var size: [Float] = []
    private var baseBrightness: [Float] = []
    private var travelled: [Float] = []

    /// How many sparks are alive.
    public var count: Int { positionX.count }

    /// A system with no sparks, drawing from a generator seeded with `seed`. `capacity` is held
    /// between 0 and `hardCap`.
    public init(seed: UInt64, settings: ParticleSettings = ParticleSettings(), capacity: Int = ParticleSystem.hardCap) {
        self.settings = settings
        self.capacity = min(max(capacity, 0), Self.hardCap)
        generator = SeededGenerator(seed: seed)
        // Room for every spark the system can hold, so that emitting never reallocates.
        for keyPath in [
            \ParticleSystem.positionX, \.positionY, \.directionX, \.directionY,
            \.speedShare, \.size, \.baseBrightness, \.travelled,
        ] {
            self[keyPath: keyPath].reserveCapacity(self.capacity)
        }
    }

    /// Makes `count` new sparks now, or as many as there is room for: none if `count` is 0 or less.
    public mutating func burst(_ count: Int) {
        let room = min(count, capacity - self.count)
        guard room > 0 else { return }
        for _ in 0 ..< room {
            makeSpark()
        }
    }

    /// Removes every spark, keeping the room reserved for them, and drops the share of a spark not
    /// yet emitted. The generator and the last flow speed are left as they are.
    public mutating func removeAll() {
        positionX.removeAll(keepingCapacity: true)
        positionY.removeAll(keepingCapacity: true)
        directionX.removeAll(keepingCapacity: true)
        directionY.removeAll(keepingCapacity: true)
        speedShare.removeAll(keepingCapacity: true)
        size.removeAll(keepingCapacity: true)
        baseBrightness.removeAll(keepingCapacity: true)
        travelled.removeAll(keepingCapacity: true)
        pending = 0
    }

    /// Moves the sparks on by `dt` seconds at `flowSpeed` scene units a second, emits new ones at
    /// `emissionRate` a second, and removes those that have reached `reach`.
    ///
    /// A `dt` that is not a number above 0 changes nothing. A flow speed or an emission rate that is
    /// negative or not finite is taken as 0. New sparks are born all through the step, each moved on
    /// by its own random share of it, so a steady rate leaves a steady stream rather than shells one
    /// frame apart.
    public mutating func advance(by dt: Float, flowSpeed: Float, emissionRate: Float) {
        guard dt.isFinite, dt > 0 else { return }
        let flowSpeed = flowSpeed.isFinite && flowSpeed > 0 ? flowSpeed : 0
        let emissionRate = emissionRate.isFinite && emissionRate > 0 ? emissionRate : 0
        self.flowSpeed = flowSpeed

        for index in 0 ..< count {
            move(index, by: dt)
        }

        pending += emissionRate * dt
        let whole = pending.rounded(.down)
        pending -= whole
        // Only an overflow can leave the remainder without a value; start again from none.
        if !pending.isFinite {
            pending = 0
        }
        let room = capacity - count
        let emitted = whole < Float(room) ? Int(whole) : room
        for _ in 0 ..< max(emitted, 0) {
            makeSpark()
            move(count - 1, by: generator.nextUnit() * dt)
        }

        // Swapping with the last keeps the removal in a fixed order, so the same calls give the same
        // order of sparks.
        let reach = settings.reach
        var index = 0
        while index < count {
            if distanceFromCentre(index) >= reach {
                remove(index)
            } else {
                index += 1
            }
        }
    }

    /// The sparks as the renderer draws them, in storage order.
    ///
    /// Each streak runs back from the spark along its direction, as far as it travels in `streakTime`
    /// at the last step's flow speed, but no further than it has travelled, so it never reaches back
    /// past where it was born. Each spark fades in over its first `fadeInDistance` of travel and fades
    /// out from `fadeOutStart` of the reach to the reach itself.
    public func sparks() -> [Spark] {
        let settings = settings
        let fadeOutFrom = settings.fadeOutStart * settings.reach
        return (0 ..< count).map { index in
            let head = SIMD2(positionX[index], positionY[index])
            let direction = SIMD2(directionX[index], directionY[index])
            let length = min(speedShare[index] * flowSpeed * settings.streakTime, travelled[index])
            let fadeIn = Self.smoothstep(0, settings.fadeInDistance, travelled[index])
            let fadeOut = 1 - Self.smoothstep(fadeOutFrom, settings.reach, distanceFromCentre(index))
            return Spark(
                head: head,
                tail: head - direction * length,
                size: size[index],
                brightness: baseBrightness[index] * fadeIn * fadeOut
            )
        }
    }

    /// Makes one spark on the birth ring, drawing five values: its angle about the centre, its
    /// direction's turn from straight outward, its speed share, its size and its base brightness.
    private mutating func makeSpark() {
        let settings = settings
        let angle = 2 * Float.pi * generator.nextUnit()
        let heading = angle + (2 * generator.nextUnit() - 1) * settings.angularJitter
        func draw(_ range: ClosedRange<Float>) -> Float {
            range.lowerBound + generator.nextUnit() * (range.upperBound - range.lowerBound)
        }
        let share = draw(settings.speedRange)
        let sparkSize = draw(settings.sizeRange)
        let brightness = draw(settings.brightnessRange)

        positionX.append(settings.birthRadius * cos(angle))
        positionY.append(settings.birthRadius * sin(angle))
        directionX.append(cos(heading))
        directionY.append(sin(heading))
        speedShare.append(share)
        size.append(sparkSize)
        baseBrightness.append(brightness)
        travelled.append(0)
    }

    /// Moves spark `index` along its direction at its share of the flow speed for `dt` seconds.
    private mutating func move(_ index: Int, by dt: Float) {
        let step = speedShare[index] * flowSpeed * dt
        positionX[index] += directionX[index] * step
        positionY[index] += directionY[index] * step
        travelled[index] += step
    }

    /// Removes spark `index`, putting the last spark in its place.
    private mutating func remove(_ index: Int) {
        positionX.swapAt(index, count - 1)
        positionY.swapAt(index, count - 1)
        directionX.swapAt(index, count - 1)
        directionY.swapAt(index, count - 1)
        speedShare.swapAt(index, count - 1)
        size.swapAt(index, count - 1)
        baseBrightness.swapAt(index, count - 1)
        travelled.swapAt(index, count - 1)
        positionX.removeLast()
        positionY.removeLast()
        directionX.removeLast()
        directionY.removeLast()
        speedShare.removeLast()
        size.removeLast()
        baseBrightness.removeLast()
        travelled.removeLast()
    }

    private func distanceFromCentre(_ index: Int) -> Float {
        (positionX[index] * positionX[index] + positionY[index] * positionY[index]).squareRoot()
    }

    /// `u * u * (3 - 2 * u)` with `u` how far `x` is from `a` to `b`, held between 0 and 1. With `b` no
    /// greater than `a`, a step at `a`.
    private static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        guard b > a else { return x < a ? 0 : 1 }
        let u = min(max((x - a) / (b - a), 0), 1)
        return u * u * (3 - 2 * u)
    }
}
