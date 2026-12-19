import EyeCore
import Foundation
import Testing

/// A straight route along +x at a height of `y`, from 0.1 eye radii right of the centre: `count`
/// points `spacing` apart, its exit leg starting at point `exitIndex`.
private func straightRoute(
    count: Int = 101,
    spacing: Float = 0.01,
    exitIndex: Int = 60,
    y: Float = 0
) -> MazeRoute {
    MazeRoute(
        points: (0 ..< count).map { SIMD2(0.1 + Float($0) * spacing, y) },
        spacing: spacing,
        exitIndex: exitIndex,
        opening: 0,
        isAlternative: false
    )
}

/// Where a point `distance` along `straightRoute(y:)` is.
private func along(_ distance: Float, y: Float = 0) -> SIMD2<Float> {
    SIMD2(0.1 + distance, y)
}

private func near(_ a: Float, _ b: Float, within tolerance: Float = 1e-5) -> Bool {
    abs(a - b) <= tolerance
}

private func near(_ a: SIMD2<Float>, _ b: SIMD2<Float>, within tolerance: Float = 1e-5) -> Bool {
    near(a.x, b.x, within: tolerance) && near(a.y, b.y, within: tolerance)
}

/// A system on `settings` with one beam on route 0 of `routes`, its head at the route's start.
private func oneBeam(_ settings: BeamSettings = BeamSettings(), routes: [MazeRoute]) -> BeamSystem {
    var system = BeamSystem(seed: 1, settings: settings)
    system.advance(by: 1, launchRate: 1, routes: routes)
    return system
}

/// The tail's profile `u` of the tail length behind the head: 1 at the head, 0 at the tail's end.
private func profile(_ u: Float) -> Float {
    let u = min(max(u, 0), 1)
    return (1 - u) * (1 - u)
}

private func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let u = min(max((x - a) / (b - a), 0), 1)
    return u * u * (3 - 2 * u)
}

/// Checks that `segments` are joined end to end, each one's head the next one's tail.
private func expectJoined(_ segments: [Spark], sourceLocation: SourceLocation = #_sourceLocation) {
    for (previous, next) in zip(segments, segments.dropFirst()) {
        #expect(previous.head == next.tail, sourceLocation: sourceLocation)
    }
}

// MARK: - Motion and drawing

@Test func aBeamIsLaunchedAtItsRoutesStartAndItsHeadMovesAtTheSpeed() {
    let routes = [straightRoute()]
    var system = oneBeam(routes: routes)
    #expect(system.count == 1)
    #expect(system.beams[0].route == 0 && system.beams[0].head == 0)
    // At the start it has no length, so nothing is drawn.
    #expect(system.segments(routes: routes).isEmpty)

    system.advance(by: 0.2, launchRate: 0, routes: routes)
    #expect(near(system.beams[0].head, 0.15 * 0.2))
    system.advance(by: 0.1, launchRate: 0, routes: routes)
    #expect(near(system.beams[0].head, 0.15 * 0.3))

    system.settings.speed = 0.5
    system.advance(by: 0.1, launchRate: 0, routes: routes)
    #expect(near(system.beams[0].head, 0.15 * 0.3 + 0.05))
}

@Test func theSegmentsCoverTheStretchFromTailToHeadJoinedEndToEnd() {
    let routes = [straightRoute()]
    var system = oneBeam(BeamSettings(speed: 1, tailLength: 0.03), routes: routes)
    system.advance(by: 0.0537, launchRate: 0, routes: routes)
    let head = system.beams[0].head
    #expect(near(head, 0.0537))

    let segments = system.segments(routes: routes)
    // From 0.0237 to 0.0537: cut at the points at 0.03, 0.04 and 0.05, four segments.
    #expect(segments.count == 4)
    expectJoined(segments)
    #expect(near(segments.first!.tail, along(head - 0.03)))
    #expect(near(segments.last!.head, along(head)))
    for (segment, cut) in zip(segments.dropLast(), [Float(0.03), 0.04, 0.05]) {
        #expect(near(segment.head, along(cut)))
    }
    #expect(segments.allSatisfy { $0.size == 0.006 })

    // A small step moves both ends by the speed times the step, not by a whole point.
    system.advance(by: 0.001, launchRate: 0, routes: routes)
    let moved = system.segments(routes: routes)
    #expect(near(moved.last!.head, along(head + 0.001)))
    #expect(near(moved.first!.tail, along(head + 0.001 - 0.03)))
}

@Test func theStretchEndsBetweenPointsOnABentRoute() {
    // A right angle: three points along +x, then up.
    let route = MazeRoute(
        points: [SIMD2(0.1, 0), SIMD2(0.11, 0), SIMD2(0.12, 0), SIMD2(0.12, 0.01), SIMD2(0.12, 0.02)],
        spacing: 0.01, exitIndex: 4, opening: 0, isAlternative: false
    )
    var system = oneBeam(BeamSettings(speed: 1, tailLength: 0.02), routes: [route])
    system.advance(by: 0.035, launchRate: 0, routes: [route])
    let segments = system.segments(routes: [route])
    // From 0.015 to 0.035: cut at the points at 0.02 and 0.03.
    #expect(segments.count == 3)
    expectJoined(segments)
    #expect(near(segments[0].tail, SIMD2(0.115, 0)))
    #expect(near(segments[0].head, SIMD2(0.12, 0)))
    #expect(near(segments[1].head, SIMD2(0.12, 0.01)))
    #expect(near(segments[2].head, SIMD2(0.12, 0.015)))
}

@Test func theBrightnessIsOneAtTheHeadFallingAsTheSquareToTheTail() {
    let routes = [straightRoute(count: 201, spacing: 0.002, exitIndex: 150)]
    var system = oneBeam(BeamSettings(speed: 1, tailLength: 0.1), routes: routes)
    system.advance(by: 0.2, launchRate: 0, routes: routes)
    let head = system.beams[0].head
    let segments = system.segments(routes: routes)
    // The points strictly inside the stretch from 0.1 to 0.2 cut it into 50, or 51 should the point
    // at 0.1 fall a rounding error inside it.
    #expect((50 ... 51).contains(segments.count))
    // Each segment's brightness is the profile at its middle.
    for segment in segments {
        let middle = 0.5 * (segment.head.x + segment.tail.x) - 0.1
        let expected = profile((head - middle) / 0.1)
        #expect(near(segment.brightness, expected, within: 1e-4), "\(segment)")
    }
    // Brightest at the head, almost 1, and fading towards the tail, almost 0.
    #expect(segments.last!.brightness > 0.98)
    #expect(segments.first!.brightness < 0.001)
    #expect(zip(segments, segments.dropFirst()).allSatisfy { $0.brightness < $1.brightness })
}

@Test func aLongStretchIsDrawnInAtMostSixtyFourSegments() {
    // A tail of 0.5 over points 0.001 apart: 500 points inside the stretch.
    let routes = [straightRoute(count: 1001, spacing: 0.001, exitIndex: 900)]
    var system = oneBeam(BeamSettings(speed: 1, tailLength: 0.5), routes: routes)
    system.advance(by: 0.6037, launchRate: 0, routes: routes)
    let head = system.beams[0].head
    let segments = system.segments(routes: routes)
    #expect(segments.count <= BeamSystem.segmentLimit)
    #expect(segments.count >= 60)
    expectJoined(segments)
    #expect(near(segments.first!.tail, along(head - 0.5)))
    #expect(near(segments.last!.head, along(head)))
    #expect(BeamSystem.segmentLimit == 64)

    // The points taken are every nth from the route's start, so they stay as the beam moves.
    let cuts = Set(segments.dropLast().map(\.head.x))
    system.advance(by: 0.0004, launchRate: 0, routes: routes)
    let moved = Set(system.segments(routes: routes).dropLast().map(\.head.x))
    #expect(cuts.intersection(moved).count >= cuts.count - 1)
}

// MARK: - The exit

@Test func theBeamFadesOutBeyondItsOpeningAndIsRemovedOnceItsTailHasPassed() {
    // The exit leg starts at 0.6; the beam is gone at 0.6 + 0.2.
    let routes = [straightRoute(exitIndex: 60)]
    let settings = BeamSettings(speed: 1, tailLength: 0.1, exitReach: 0.2)
    var system = oneBeam(settings, routes: routes)
    #expect(near(system.exitStart(of: routes[0]), 0.6))
    #expect(near(system.end(of: routes[0]), 0.8))

    // Before the opening, no fade.
    system.advance(by: 0.55, launchRate: 0, routes: routes)
    var head = system.beams[0].head
    for segment in system.segments(routes: routes) {
        let middle = 0.5 * (segment.head.x + segment.tail.x) - 0.1
        #expect(near(segment.brightness, profile((head - middle) / 0.1), within: 1e-4))
    }

    // Across the exit: the profile times a smoothstep down from 1 at the opening to 0 at the end.
    system.advance(by: 0.2, launchRate: 0, routes: routes)
    head = system.beams[0].head
    var faded = 0
    for segment in system.segments(routes: routes) {
        let middle = 0.5 * (segment.head.x + segment.tail.x) - 0.1
        let fade = 1 - smoothstep(0.6, 0.8, middle)
        if middle > 0.6 { faded += 1 }
        #expect(near(segment.brightness, profile((head - middle) / 0.1) * fade, within: 1e-4))
    }
    #expect(faded > 0)

    // Past the end the beam is dark, though it is still alive until its tail has passed.
    system.advance(by: 0.1, launchRate: 0, routes: routes)
    head = system.beams[0].head
    #expect(head - 0.1 < 0.8)
    for segment in system.segments(routes: routes) {
        let middle = 0.5 * (segment.head.x + segment.tail.x) - 0.1
        #expect(middle < 0.8)
    }
    system.advance(by: 0.04, launchRate: 0, routes: routes)
    #expect(system.count == 1)
    system.advance(by: 0.02, launchRate: 0, routes: routes)
    #expect(system.count == 0)
}

@Test func withAnExitReachOfZeroTheBeamIsGoneAtTheOpening() {
    let routes = [straightRoute(exitIndex: 30)]
    var system = oneBeam(BeamSettings(speed: 1, tailLength: 0.1, exitReach: 0), routes: routes)
    #expect(system.end(of: routes[0]) == system.exitStart(of: routes[0]))
    system.advance(by: 0.35, launchRate: 0, routes: routes)
    let segments = system.segments(routes: routes)
    #expect(!segments.isEmpty)
    for segment in segments {
        // No segment beyond the opening is drawn; those before it are not faded.
        let middle = 0.5 * (segment.head.x + segment.tail.x) - 0.1
        #expect(middle < 0.3)
        #expect(near(segment.brightness, profile((0.35 - middle) / 0.1), within: 1e-4))
    }
    // Removed once its tail has passed the opening.
    system.advance(by: 0.049, launchRate: 0, routes: routes)
    #expect(system.count == 1)
    system.advance(by: 0.002, launchRate: 0, routes: routes)
    #expect(system.count == 0)
}

@Test func aBeamEndsNoLaterThanItsRoute() {
    // An exit leg of 0.1, shorter than the reach of 0.25.
    let routes = [straightRoute(count: 41, exitIndex: 30)]
    var system = oneBeam(BeamSettings(speed: 1, tailLength: 0.05, exitReach: 0.25), routes: routes)
    #expect(near(system.end(of: routes[0]), 0.4))
    system.advance(by: 0.43, launchRate: 0, routes: routes)
    // The stretch stops at the route's end.
    let segments = system.segments(routes: routes)
    #expect(segments.allSatisfy { $0.head.x <= 0.5 + 1e-5 })
    system.advance(by: 0.03, launchRate: 0, routes: routes)
    #expect(system.count == 0)
}

// MARK: - The launcher

@Test func theLaunchRateIsKeptOverShortStepsByCarryingTheFraction() {
    // A slow beam on a long route, so none finishes: 3 a second over steps of 1/8 s.
    let routes = [straightRoute(count: 1001)]
    var system = BeamSystem(seed: 1, settings: BeamSettings(speed: 0.001))
    var counts: [Int] = []
    for _ in 0 ..< 16 {
        system.advance(by: 0.125, launchRate: 3, routes: routes)
        counts.append(system.count)
    }
    #expect(counts == [0, 0, 1, 1, 1, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6])
    #expect(system.beams.allSatisfy { $0.route == 0 })
}

@Test func noMoreThanThirtyTwoBeamsAreAlive() {
    let routes = [straightRoute(count: 1001)]
    var system = BeamSystem(seed: 1, settings: BeamSettings(speed: 0.001))
    #expect(BeamSystem.hardCap == 32)
    system.advance(by: 1, launchRate: 100, routes: routes)
    #expect(system.count == 32)
    system.advance(by: 1, launchRate: 100, routes: routes)
    #expect(system.count == 32)
}

@Test func withoutRoutesNoBeamIsLaunchedAndNoneIsPending() {
    let routes = [straightRoute(count: 1001), straightRoute(count: 1001, y: 0.1), straightRoute(count: 1001, y: 0.2)]
    var system = BeamSystem(seed: 1, settings: BeamSettings(speed: 0.001))
    for _ in 0 ..< 3 {
        system.advance(by: 0.25, launchRate: 2, routes: [])
    }
    #expect(system.count == 0)
    // Routes arriving do not start with a burst.
    system.advance(by: 0.25, launchRate: 2, routes: routes)
    #expect(system.count == 0)
    system.advance(by: 0.25, launchRate: 2, routes: routes)
    #expect(system.count == 1)

    // Beams whose route is gone are removed, and with no routes at all every beam is.
    system.advance(by: 10, launchRate: 2, routes: routes)
    #expect(system.count == 21)
    #expect(Set(system.beams.map(\.route)).count > 1)
    let onFirst = system.beams.filter { $0.route == 0 }.count
    system.advance(by: 0.01, launchRate: 0, routes: [routes[0]])
    #expect(system.count == onFirst)
    #expect(system.beams.allSatisfy { $0.route == 0 })
    #expect(system.segments(routes: [routes[0]]).count > 0)
    // A route no longer given is not drawn either.
    #expect(BeamSystem(seed: 1).segments(routes: []).isEmpty)
    system.advance(by: 0.01, launchRate: 2, routes: [])
    #expect(system.count == 0)
}

@Test func theRoutesAreChosenAtRandomAndTheSameSeedGivesTheSameBeams() {
    let routes = (0 ..< 10).map { straightRoute(count: 1001, y: Float($0) * 0.05) }
    func run(seed: UInt64) -> BeamSystem {
        var system = BeamSystem(seed: seed, settings: BeamSettings(speed: 0.001))
        // One a step.
        for _ in 0 ..< 20 {
            system.advance(by: 0.125, launchRate: 8, routes: routes)
        }
        return system
    }
    let first = run(seed: 5)
    #expect(first.count == 20)
    #expect(first == run(seed: 5))
    #expect(first.segments(routes: routes) == run(seed: 5).segments(routes: routes))
    #expect(first.beams.map(\.route) != run(seed: 6).beams.map(\.route))
    // Different routes, each among those given.
    let chosen = Set(first.beams.map(\.route))
    #expect(chosen.count >= 5)
    #expect(chosen.allSatisfy { (0 ..< 10).contains($0) })
}

@Test func aBadStepOrRateChangesNothing() {
    let routes = [straightRoute(count: 1001)]
    var system = BeamSystem(seed: 1)
    system.advance(by: 1, launchRate: 2, routes: routes)
    let before = system
    for step in [Float(0), -1, .nan, .infinity] {
        system.advance(by: step, launchRate: 2, routes: routes)
        #expect(system == before, "\(step)")
    }
    for rate in [Float(-1), .nan, .infinity, -.infinity] {
        var copy = before
        copy.advance(by: 1, launchRate: rate, routes: routes)
        #expect(copy.count == before.count, "\(rate)")
    }
}

@Test func removeAllRemovesEveryBeamAndWhatIsPending() {
    let routes = [straightRoute(count: 1001)]
    var system = BeamSystem(seed: 1, settings: BeamSettings(speed: 0.001))
    system.advance(by: 1.75, launchRate: 2, routes: routes)
    #expect(system.count == 3)
    system.removeAll()
    #expect(system.count == 0)
    #expect(system.segments(routes: routes).isEmpty)
    // The half beam pending was dropped.
    system.advance(by: 0.25, launchRate: 2, routes: routes)
    #expect(system.count == 0)
}

@Test func tuningGivesTheBeamsSettings() {
    #expect(Tuning.defaults.beamSettings == BeamSettings())
    var tuning = Tuning.defaults
    tuning.beamSpeed = 0.4
    tuning.beamTail = 0.2
    tuning.beamExitReach = 0
    tuning.beamWidth = 0.01
    #expect(tuning.beamSettings == BeamSettings(speed: 0.4, tailLength: 0.2, exitReach: 0, width: 0.01))
    // Out of range, the settings are the clamped values.
    tuning.beamSpeed = 5
    #expect(tuning.beamSettings.speed == 1)
}
