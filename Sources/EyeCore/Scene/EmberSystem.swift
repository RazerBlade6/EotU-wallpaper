import Foundation

/// How the embers move, look and die. The defaults are the embers' look. All are tuning values:
/// `Tuning.emberSettings` makes the settings from a tuning, and `Tuning.defaults` gives these defaults.
public struct EmberSettings: Sendable, Equatable {
    /// How fast an ember drifts along its heading, in scene units a second, before its own share.
    public var speed: Float
    /// How fast every ember rises, in scene units a second, on top of its drift.
    public var rise: Float
    /// The furthest an ember's heading turns from straight outward, in radians.
    public var wander: Float
    /// How fast an ember's heading wanders, in radians a second, before its own shares.
    public var wanderRate: Float
    /// How deep an ember's flicker is, from 0, none, to 1, down to nothing at the bottom of each blink.
    public var flickerDepth: Float
    /// How often an ember blinks, in hertz, before its own share.
    public var flickerRate: Float
    /// How long an ember lives, in seconds, before its own share.
    public var lifetime: Float
    /// An ember's size, in scene units, before its own share: the distance from its centre at which
    /// its light has fallen to 1/e, as a spark's size is.
    public var size: Float

    public init(
        speed: Float = 0.03,
        rise: Float = 0.02,
        wander: Float = 0.6,
        wanderRate: Float = 0.8,
        flickerDepth: Float = 0.7,
        flickerRate: Float = 0.8,
        lifetime: Float = 6,
        size: Float = 0.002
    ) {
        self.speed = speed
        self.rise = rise
        self.wander = wander
        self.wanderRate = wanderRate
        self.flickerDepth = flickerDepth
        self.flickerRate = flickerRate
        self.lifetime = lifetime
        self.size = size
    }
}

/// The embers that drift off the eye's spokes, simulated on the CPU.
///
/// Every ember is born at one of the points the caller gives, scaled by the eye's size, and drifts
/// outward from the centre and upward, its heading meandering gently about the direction from the
/// centre to its birth point. It fades in, blinks softly as it goes and fades out again, and dies when
/// its lifetime is over. The random values come from a `SeededGenerator` in a fixed order, so the same
/// seed and the same calls give the same embers, on every machine.
///
/// Each ember's shares of the settings are drawn at its birth and kept; the settings themselves are
/// read at every step, so a change moves the embers already alive. As with `ParticleSystem`, the
/// embers are held as one array per quantity, there are never more than `capacity` of them, itself no
/// more than `hardCap`, and once the room is reserved no step allocates.
public struct EmberSystem: Sendable, Equatable {
    /// The most embers any system holds, and the most the renderer draws.
    public static let hardCap = 1024

    /// The range each ember's shares of the speed, the lifetime, the size and the flicker rate are
    /// drawn from at its birth.
    public static let shareRange: ClosedRange<Float> = 0.6 ... 1.4
    /// The range each ember's base brightness is drawn from at its birth.
    public static let brightnessRange: ClosedRange<Float> = 0.5 ... 1
    /// The ranges an ember's two shares of the wander rate are drawn from at its birth. They do not
    /// overlap, so the two waves of its heading never run at the same rate and never lock together.
    public static let firstWanderShareRange: ClosedRange<Float> = 0.8 ... 1.2
    public static let secondWanderShareRange: ClosedRange<Float> = 1.5 ... 1.9
    /// The share of an ember's life over which it fades in.
    public static let fadeInShare: Float = 0.15
    /// The share of an ember's life, at its end, over which it fades out.
    public static let fadeOutShare: Float = 0.4

    /// How the embers move, look and die. A change applies to the embers already alive too.
    public var settings: EmberSettings
    /// The most embers this system holds, between 0 and `hardCap`.
    public let capacity: Int

    private var generator: SeededGenerator
    /// The share of an ember not yet emitted, carried from step to step so that the rate is kept
    /// however short the steps are.
    private var pending: Float = 0

    private var positionX: [Float] = []
    private var positionY: [Float] = []
    private var outwardAngle: [Float] = []
    private var speedShare: [Float] = []
    private var lifetimeShare: [Float] = []
    private var sizeShare: [Float] = []
    private var baseBrightness: [Float] = []
    private var firstWanderShare: [Float] = []
    private var secondWanderShare: [Float] = []
    private var firstWanderPhase: [Float] = []
    private var secondWanderPhase: [Float] = []
    private var flickerShare: [Float] = []
    private var flickerPhase: [Float] = []
    private var age: [Float] = []

    /// How many embers are alive.
    public var count: Int { positionX.count }

    /// A system with no embers, drawing from a generator seeded with `seed`. `capacity` is held
    /// between 0 and `hardCap`.
    public init(seed: UInt64, settings: EmberSettings = EmberSettings(), capacity: Int = EmberSystem.hardCap) {
        self.settings = settings
        self.capacity = min(max(capacity, 0), Self.hardCap)
        generator = SeededGenerator(seed: seed)
        // Room for every ember the system can hold, so that emitting never reallocates.
        for keyPath in Self.quantities {
            self[keyPath: keyPath].reserveCapacity(self.capacity)
        }
    }

    /// Removes every ember, keeping the room reserved for them, and drops the share of an ember not
    /// yet emitted. The generator is left as it is.
    public mutating func removeAll() {
        for keyPath in Self.quantities {
            self[keyPath: keyPath].removeAll(keepingCapacity: true)
        }
        pending = 0
    }

    /// Moves the embers on by `dt` seconds, removes those whose lives are over, and emits new ones at
    /// `emissionRate` a second, each born at a random one of `sources` times `eyeScale`, with an age
    /// of 0.
    ///
    /// `sources` are in eye units, as `SpokePoints` gives them. A `dt` that is not a number above 0
    /// changes nothing. An emission rate or an eye scale that is negative or not finite is taken as
    /// 0. With no sources no ember is born, and the share of an ember not yet emitted is dropped, so
    /// that sources arriving later do not start with a burst.
    ///
    /// Each ember's heading is its outward angle turned by `wander` times the mean of two sine waves
    /// of its age, at the wander rate times its two wander shares, so it never turns further than
    /// `wander` from straight outward. Its velocity is the speed times its speed share along its
    /// heading, plus the rise straight up.
    public mutating func advance(by dt: Float, eyeScale: Float, emissionRate: Float, sources: [SIMD2<Float>]) {
        guard dt.isFinite, dt > 0 else { return }
        let eyeScale = eyeScale.isFinite && eyeScale > 0 ? eyeScale : 0
        let emissionRate = emissionRate.isFinite && emissionRate > 0 ? emissionRate : 0
        let settings = settings

        for index in 0 ..< count {
            age[index] += dt
            let t = age[index]
            let wave = sin(settings.wanderRate * firstWanderShare[index] * t + firstWanderPhase[index])
                + sin(settings.wanderRate * secondWanderShare[index] * t + secondWanderPhase[index])
            let heading = outwardAngle[index] + settings.wander * 0.5 * wave
            let speed = settings.speed * speedShare[index]
            positionX[index] += speed * cos(heading) * dt
            positionY[index] += (speed * sin(heading) + settings.rise) * dt
        }

        // Swapping with the last keeps the removal in a fixed order, so the same calls give the same
        // order of embers.
        var index = 0
        while index < count {
            if age[index] >= settings.lifetime * lifetimeShare[index] {
                remove(index)
            } else {
                index += 1
            }
        }

        guard !sources.isEmpty else {
            pending = 0
            return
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
            makeEmber(sources: sources, eyeScale: eyeScale)
        }
    }

    /// The embers as the renderer draws them, in storage order: each a round dot, its head and tail
    /// both at the ember, its size the size times its size share.
    ///
    /// An ember's brightness is its base brightness times a fade-in, a smoothstep over the first
    /// `fadeInShare` of its life, a fade-out, a smoothstep down over the last `fadeOutShare` of it,
    /// and its flicker, 1 less the flicker depth times a wave from 0 to 1 at the flicker rate times
    /// its flicker share. The depth is held between 0 and 1, so the flicker is never below 0, and an
    /// ember is dark at its birth and at its death.
    public func sparks() -> [Spark] {
        let settings = settings
        let depth = min(max(settings.flickerDepth, 0), 1)
        return (0 ..< count).map { index in
            let position = SIMD2(positionX[index], positionY[index])
            let life = settings.lifetime * lifetimeShare[index]
            let t = age[index]
            let fadeIn = Self.smoothstep(0, Self.fadeInShare * life, t)
            let fadeOut = 1 - Self.smoothstep((1 - Self.fadeOutShare) * life, life, t)
            let rate = settings.flickerRate * flickerShare[index]
            let wave = 0.5 + 0.5 * sin(2 * Float.pi * rate * t + flickerPhase[index])
            let flicker = 1 - depth * wave
            return Spark(
                head: position,
                tail: position,
                size: settings.size * sizeShare[index],
                brightness: baseBrightness[index] * fadeIn * fadeOut * flicker
            )
        }
    }

    /// Makes one ember at a random one of `sources` times `eyeScale`, drawing eleven values: which
    /// source, its speed share, its lifetime share, its size share, its base brightness, its two
    /// wander shares and their two phases, its flicker share and its flicker's phase.
    private mutating func makeEmber(sources: [SIMD2<Float>], eyeScale: Float) {
        // The top 32 bits times the count, over 2^32: an index below the count, as even as can be.
        let choice = Int(((generator.next() >> 32) * UInt64(sources.count)) >> 32)
        let source = sources[min(choice, sources.count - 1)]
        func draw(_ range: ClosedRange<Float>) -> Float {
            range.lowerBound + generator.nextUnit() * (range.upperBound - range.lowerBound)
        }
        let speed = draw(Self.shareRange)
        let lifetime = draw(Self.shareRange)
        let size = draw(Self.shareRange)
        let brightness = draw(Self.brightnessRange)
        let firstShare = draw(Self.firstWanderShareRange)
        let secondShare = draw(Self.secondWanderShareRange)
        let firstPhase = 2 * Float.pi * generator.nextUnit()
        let secondPhase = 2 * Float.pi * generator.nextUnit()
        let flicker = draw(Self.shareRange)
        let phase = 2 * Float.pi * generator.nextUnit()

        positionX.append(source.x * eyeScale)
        positionY.append(source.y * eyeScale)
        outwardAngle.append(atan2(source.y, source.x))
        speedShare.append(speed)
        lifetimeShare.append(lifetime)
        sizeShare.append(size)
        baseBrightness.append(brightness)
        firstWanderShare.append(firstShare)
        secondWanderShare.append(secondShare)
        firstWanderPhase.append(firstPhase)
        secondWanderPhase.append(secondPhase)
        flickerShare.append(flicker)
        flickerPhase.append(phase)
        age.append(0)
    }

    /// Removes ember `index`, putting the last ember in its place.
    private mutating func remove(_ index: Int) {
        let last = count - 1
        for keyPath in Self.quantities {
            self[keyPath: keyPath].swapAt(index, last)
            self[keyPath: keyPath].removeLast()
        }
    }

    /// Every per-ember array, in one order, for reserving, removing and clearing them together.
    private static let quantities: [WritableKeyPath<EmberSystem, [Float]> & Sendable] = [
        \.positionX, \.positionY, \.outwardAngle, \.speedShare, \.lifetimeShare, \.sizeShare,
        \.baseBrightness, \.firstWanderShare, \.secondWanderShare, \.firstWanderPhase, \.secondWanderPhase,
        \.flickerShare, \.flickerPhase, \.age,
    ]

    /// `u * u * (3 - 2 * u)` with `u` how far `x` is from `a` to `b`, held between 0 and 1. With `b` no
    /// greater than `a`, a step at `a`.
    private static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        guard b > a else { return x < a ? 0 : 1 }
        let u = min(max((x - a) / (b - a), 0), 1)
        return u * u * (3 - 2 * u)
    }
}
