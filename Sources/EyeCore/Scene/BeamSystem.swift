import Foundation

/// How the beams move and look. The defaults are the beams' look. All are tuning values:
/// `Tuning.beamSettings` makes the settings from a tuning, and `Tuning.defaults` gives these defaults.
///
/// Lengths are in eye units, as `MazeRoute` gives its points: eye radii.
public struct BeamSettings: Sendable, Equatable {
    /// How fast a beam's head travels along its route, in eye radii a second.
    public var speed: Float
    /// How far behind its head a beam's tail reaches, in eye radii: the beam's light fades over it to
    /// nothing at the tail's end.
    public var tailLength: Float
    /// How far beyond its route's opening a beam flies on, in eye radii, fading as it goes, before it
    /// is gone. 0 is gone at the opening.
    public var exitReach: Float
    /// A beam's width, in eye radii: the distance from its centre line at which its light has fallen
    /// to 1/e, as a spark's size is.
    public var width: Float

    public init(speed: Float = 0.15, tailLength: Float = 0.10, exitReach: Float = 0.25, width: Float = 0.006) {
        self.speed = speed
        self.tailLength = tailLength
        self.exitReach = exitReach
        self.width = width
    }
}

/// The beams of light that run from the eye's hole along the channels of its maze, simulated on the
/// CPU.
///
/// Each beam travels along one of the routes the caller gives, as `MazePaths` finds them: its head
/// starts at the route's start, on the hole's radius, and moves on at the speed, with a tail fading
/// behind it. Once past its route's opening it flies on along the route's straight exit leg, fading
/// out over the exit reach, and it has finished when its tail has passed where it is gone.
///
/// The beams are launched at a steady rate, each on a route chosen at random. The random values come
/// from a `SeededGenerator` in a fixed order, so the same seed and the same calls give the same beams,
/// on every machine. The settings are read at every step, so a change moves the beams already alive.
/// There are never more than `hardCap` beams, and once the room is reserved no step allocates.
public struct BeamSystem: Sendable, Equatable {
    /// The most beams any system holds.
    public static let hardCap = 32
    /// The most segments one beam is drawn in.
    public static let segmentLimit = 64

    /// One live beam.
    public struct Beam: Sendable, Equatable {
        /// The index of the beam's route in the routes it travels along.
        public var route: Int
        /// How far the beam's head has travelled along its route from the route's start, in eye radii.
        public var head: Float
    }

    /// How the beams move and look. A change applies to the beams already alive too.
    public var settings: BeamSettings

    /// The live beams, the earliest launched first.
    public private(set) var beams: [Beam] = []

    private var generator: SeededGenerator
    /// The share of a beam not yet launched, carried from step to step so that the rate is kept
    /// however short the steps are.
    private var pending: Float = 0

    /// How many beams are alive.
    public var count: Int { beams.count }

    /// A system with no beams, drawing from a generator seeded with `seed`.
    public init(seed: UInt64, settings: BeamSettings = BeamSettings()) {
        self.settings = settings
        generator = SeededGenerator(seed: seed)
        beams.reserveCapacity(Self.hardCap)
    }

    /// Removes every beam, keeping the room reserved for them, and drops the share of a beam not yet
    /// launched. The generator is left as it is.
    public mutating func removeAll() {
        beams.removeAll(keepingCapacity: true)
        pending = 0
    }

    /// Moves every beam's head on by the speed times `step` seconds, removes the beams that have
    /// finished, then launches new ones at `launchRate` a second, each on a route of `routes` chosen
    /// at random, with its head at the route's start.
    ///
    /// A `step` that is not a number above 0 changes nothing. A launch rate that is negative or not
    /// finite is taken as 0. A beam has finished when its tail has passed its end, `end(of:)`, and a
    /// beam whose route is no longer among `routes` is removed. A launch that would take the beams
    /// beyond `hardCap` is dropped. With no routes no beam is launched, and the share of a beam not
    /// yet launched is dropped, so that routes arriving later do not start with a burst.
    public mutating func advance(by step: Float, launchRate: Float, routes: [MazeRoute]) {
        guard step.isFinite, step > 0 else { return }
        let launchRate = launchRate.isFinite && launchRate > 0 ? launchRate : 0
        let settings = settings

        for index in beams.indices {
            beams[index].head += settings.speed * step
        }
        // In order, so the same calls give the same order of beams.
        beams.removeAll { beam in
            guard beam.route < routes.count else { return true }
            return beam.head - settings.tailLength >= Self.end(of: routes[beam.route], settings: settings)
        }

        guard !routes.isEmpty else {
            pending = 0
            return
        }
        pending += launchRate * step
        let whole = pending.rounded(.down)
        pending -= whole
        // Only an overflow can leave the remainder without a value; start again from none.
        if !pending.isFinite {
            pending = 0
        }
        let room = Self.hardCap - count
        let launched = whole < Float(room) ? Int(whole) : room
        for _ in 0 ..< max(launched, 0) {
            // The top 32 bits times the count, over 2^32: an index below the count, as even as can be.
            let choice = Int(((generator.next() >> 32) * UInt64(routes.count)) >> 32)
            beams.append(Beam(route: min(choice, routes.count - 1), head: 0))
        }
    }

    /// Where a beam on `route` is gone, in eye radii along the route from its start: the exit reach
    /// beyond the start of its exit leg, but no further than the route's end.
    public func end(of route: MazeRoute) -> Float {
        Self.end(of: route, settings: settings)
    }

    /// Where the exit leg of `route` starts, in eye radii along the route from its start: at its
    /// opening.
    public func exitStart(of route: MazeRoute) -> Float {
        Self.exitStart(of: route)
    }

    private static func end(of route: MazeRoute, settings: BeamSettings) -> Float {
        min(route.length, exitStart(of: route) + max(settings.exitReach, 0))
    }

    private static func exitStart(of route: MazeRoute) -> Float {
        route.spacing * Float(route.exitIndex)
    }

    /// The beams as the renderer draws them, in eye units, as the sparks of each beam in turn: the
    /// stretch of its route from its tail, the tail length behind its head, to its head, cut into
    /// segments along the route's points.
    ///
    /// The stretch starts no earlier than the route's start and ends no later than its end, and its
    /// two ends are taken between the route's points, so that a beam moves smoothly rather than a
    /// point at a time. A stretch over more than `segmentLimit` segments takes every nth of the
    /// route's points, counted from the route's start, so the points taken do not change as the beam
    /// moves. Each segment's tail is its end nearer the route's start, its size the width, and its
    /// brightness, taken at its middle, the product of the tail's profile, `(1 - u)^2` with `u` the
    /// distance behind the head over the tail length, and the exit's fade: 1 up to the start of the
    /// exit leg, falling by a smoothstep to 0 at the exit reach beyond it. Segments with no
    /// brightness are left out, and a beam whose route is not among `routes` has none.
    public func segments(routes: [MazeRoute]) -> [Spark] {
        let settings = settings
        var sparks: [Spark] = []
        for beam in beams where beam.route < routes.count {
            appendSegments(of: beam, on: routes[beam.route], settings: settings, to: &sparks)
        }
        return sparks
    }

    /// Appends the segments of `beam`, on `route`, to `sparks`.
    private func appendSegments(of beam: Beam, on route: MazeRoute, settings: BeamSettings, to sparks: inout [Spark]) {
        let tailLength = settings.tailLength
        guard tailLength > 0, route.points.count >= 2, route.spacing > 0 else { return }
        let from = max(beam.head - tailLength, 0)
        let to = min(beam.head, route.length)
        guard to > from else { return }

        // The route's points strictly inside the stretch, every nth of them.
        let spacing = route.spacing
        let firstInside = Int((from / spacing).rounded(.down)) + 1
        let lastInside = Int((to / spacing).rounded(.up)) - 1
        let inside = max(lastInside - firstInside + 1, 0)
        let every = max(Int((Float(inside) / Float(Self.segmentLimit - 1)).rounded(.up)), 1)

        let exitStart = Self.exitStart(of: route)
        let exitEnd = exitStart + max(settings.exitReach, 0)
        func brightness(at distance: Float) -> Float {
            let u = min(max((beam.head - distance) / tailLength, 0), 1)
            let fade = 1 - Self.smoothstep(exitStart, exitEnd, distance)
            return (1 - u) * (1 - u) * fade
        }
        func append(_ start: Float, _ end: Float) {
            let level = brightness(at: 0.5 * (start + end))
            guard level > 0 else { return }
            sparks.append(Spark(
                head: Self.position(at: end, on: route),
                tail: Self.position(at: start, on: route),
                size: settings.width,
                brightness: level
            ))
        }

        var start = from
        if inside > 0 {
            // The first multiple of `every` at or after the first point inside.
            var index = (firstInside + every - 1) / every * every
            while index <= lastInside {
                let distance = Float(index) * spacing
                append(start, distance)
                start = distance
                index += every
            }
        }
        append(start, to)
    }

    /// The point `distance` eye radii along `route` from its start, between the two points either
    /// side of it. `route` has at least two points.
    private static func position(at distance: Float, on route: MazeRoute) -> SIMD2<Float> {
        let points = route.points
        let along = max(distance / route.spacing, 0)
        let index = min(Int(along.rounded(.down)), points.count - 2)
        let fraction = min(along - Float(index), 1)
        return points[index] + (points[index + 1] - points[index]) * fraction
    }

    /// `u * u * (3 - 2 * u)` with `u` how far `x` is from `a` to `b`, held between 0 and 1. With `b` no
    /// greater than `a`, a step at `a`.
    private static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        guard b > a else { return x < a ? 0 : 1 }
        let u = min(max((x - a) / (b - a), 0), 1)
        return u * u * (3 - 2 * u)
    }
}
