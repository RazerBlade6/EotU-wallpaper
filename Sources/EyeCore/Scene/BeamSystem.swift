import Foundation

/// How the beams look and leave. The defaults are the beams' look. All are tuning values:
/// `Tuning.beamSettings` makes the settings from a tuning, and `Tuning.defaults` gives these defaults.
/// A beam's speed is its own, given at its launch.
///
/// Lengths are in eye units, as `MazeRoute` gives its points: eye radii.
public struct BeamSettings: Sendable, Equatable {
    /// How far behind its head a beam's tail reaches, in eye radii: the beam's light fades over it to
    /// nothing at the tail's end.
    public var tailLength: Float
    /// How far beyond its route's opening a beam flies on, in eye radii, fading as it goes, before it
    /// is gone. 0 is gone at the opening.
    public var exitReach: Float
    /// A beam's width, in eye radii: the distance from its centre line at which its light has fallen
    /// to 1/e, as a spark's size is.
    public var width: Float

    public init(tailLength: Float = 0.10, exitReach: Float = 0.25, width: Float = 0.006) {
        self.tailLength = tailLength
        self.exitReach = exitReach
        self.width = width
    }
}

/// The routes the beams travel along, with how far each pair of them share their start, worked out
/// once when the routes are given.
///
/// Two routes share their start over the stretch from their starts along which each point of one
/// lies within `sharedReach` of the same point of the other, counted from the start: the k-th of
/// one with the k-th of the other. A route shares the whole of itself with itself.
public struct BeamRoutes: Sendable, Equatable {
    /// How near the same points of two routes must be for the routes to share them, in eye units: 4
    /// source pixels.
    public static let sharedReach: Float = 4 / EyeArt.radius

    /// The routes, in the order given.
    public let routes: [MazeRoute]
    /// `shared(a, b)` for every pair, row `a` after row `a - 1`.
    private let table: [Float]

    /// The routes of `routes`, with the stretch each pair of them share.
    public init(_ routes: [MazeRoute] = []) {
        self.routes = routes
        let count = routes.count
        var table = [Float](repeating: 0, count: count * count)
        for a in 0 ..< count {
            table[a * count + a] = routes[a].length
            for b in a + 1 ..< count {
                let shared = Self.shared(routes[a], routes[b])
                table[a * count + b] = shared
                table[b * count + a] = shared
            }
        }
        self.table = table
    }

    /// How many routes there are.
    public var count: Int { routes.count }

    /// How far, in eye radii, the routes at `a` and `b` share their start; the whole route when they
    /// are the same. Both are indices of `routes`.
    public func shared(_ a: Int, _ b: Int) -> Float {
        table[a * routes.count + b]
    }

    /// How far, in eye radii, `a` and `b` share their start: the length along them over which their
    /// k-th points lie within `sharedReach` of each other, from their starts, measured at the smaller
    /// of their spacings. With m points shared it is m - 1 spacings, so a pair whose first points are
    /// apart share nothing, and a route shares its whole length with itself.
    public static func shared(_ a: MazeRoute, _ b: MazeRoute) -> Float {
        let count = min(a.points.count, b.points.count)
        let reach = sharedReach * sharedReach
        var matched = 0
        while matched < count {
            let offset = a.points[matched] - b.points[matched]
            guard (offset * offset).sum() <= reach else { break }
            matched += 1
        }
        return Float(max(matched - 1, 0)) * min(a.spacing, b.spacing)
    }
}

/// The beams of light that run from the eye's hole along the channels of its maze, simulated on the
/// CPU.
///
/// Each beam travels along one of the routes the caller gives, as `MazePaths` finds them: its head
/// starts at the route's start, on the hole's radius, and moves on at its own speed, given at its
/// launch, with a tail fading behind it. Once past its route's opening it flies on along the route's
/// straight exit leg, fading out over the exit reach, and it has finished when its tail has passed
/// where it is gone.
///
/// The caller launches the beams, `launch(_:speed:routes:)`, each on a route chosen so that beams
/// launched close together spread over different channels rather than following one another and
/// seeming to fork. The random values come from a `SeededGenerator` in a fixed order, so the same
/// seed and the same calls give the same beams, on every machine. The settings are read at every
/// step, so a change applies to the beams already alive. There are never more than `hardCap` beams,
/// and once the room is reserved no step allocates.
public struct BeamSystem: Sendable, Equatable {
    /// The most beams any system holds.
    public static let hardCap = 48
    /// The most segments one beam is drawn in.
    public static let segmentLimit = 64
    /// How many routes are drawn at random for each beam launched, the one it is launched on the best
    /// of them.
    public static let candidateCount = 6

    /// One live beam.
    public struct Beam: Sendable, Equatable {
        /// The index of the beam's route in the routes it travels along.
        public var route: Int
        /// How far the beam's head has travelled along its route from the route's start, in eye radii.
        public var head: Float
        /// How fast the beam's head travels along its route, in eye radii a second: set at its launch
        /// and kept for its life.
        public var speed: Float
    }

    /// How the beams look and leave. A change applies to the beams already alive too.
    public var settings: BeamSettings

    /// The live beams, the earliest launched first.
    public private(set) var beams: [Beam] = []

    private var generator: SeededGenerator

    /// How many beams are alive.
    public var count: Int { beams.count }

    /// A system with no beams, drawing from a generator seeded with `seed`.
    public init(seed: UInt64, settings: BeamSettings = BeamSettings()) {
        self.settings = settings
        generator = SeededGenerator(seed: seed)
        beams.reserveCapacity(Self.hardCap)
    }

    /// Removes every beam, keeping the room reserved for them. The generator is left as it is.
    public mutating func removeAll() {
        beams.removeAll(keepingCapacity: true)
    }

    /// Moves every beam's head on by its speed times `step` seconds, then removes the beams that have
    /// finished. It launches none.
    ///
    /// A `step` that is not a number above 0 changes nothing. A beam has finished when its tail has
    /// passed its end, `end(of:)`, and a beam whose route is no longer among `routes` is removed.
    public mutating func advance(by step: Float, routes: [MazeRoute]) {
        guard step.isFinite, step > 0 else { return }
        let settings = settings

        for index in beams.indices {
            beams[index].head += beams[index].speed * step
        }
        // In order, so the same calls give the same order of beams.
        beams.removeAll { beam in
            guard beam.route < routes.count else { return true }
            return beam.head - settings.tailLength >= Self.end(of: routes[beam.route], settings: settings)
        }
    }

    /// Launches up to `count` beams at `speed`, in eye radii a second, each with its head at the start
    /// of a route of `routes`, and never more than `hardCap` alive.
    ///
    /// Each beam's route is chosen in turn, the beams already launched counting for the next: of
    /// `candidateCount` routes drawn uniformly at random, the one whose stretch shared with a beam
    /// alive, and still ahead of that beam, is shortest. A candidate's stretch ahead is the largest,
    /// over the beams alive, of `max(0, routes.shared(candidate, beam.route) - beam.head)`, and the
    /// first drawn wins a tie; so with no beam alive the first drawn is chosen. A beam whose route is
    /// not among `routes` does not count.
    ///
    /// A count not above 0, a speed that is not a number above 0, or no routes launch nothing and
    /// draw nothing.
    public mutating func launch(_ count: Int, speed: Float, routes: BeamRoutes) {
        guard count > 0, speed.isFinite, speed > 0, routes.count > 0 else { return }
        let routeCount = routes.count
        let launched = min(count, Self.hardCap - beams.count)
        for _ in 0 ..< max(launched, 0) {
            var best = 0
            var bestAhead = Float.infinity
            for _ in 0 ..< Self.candidateCount {
                // The top 32 bits times the count, over 2^32: an index below the count, as even as can
                // be.
                let candidate = min(Int(((generator.next() >> 32) * UInt64(routeCount)) >> 32), routeCount - 1)
                var ahead: Float = 0
                for beam in beams where beam.route < routeCount {
                    ahead = max(ahead, routes.shared(candidate, beam.route) - beam.head)
                }
                if ahead < bestAhead {
                    best = candidate
                    bestAhead = ahead
                }
            }
            beams.append(Beam(route: best, head: 0, speed: speed))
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
