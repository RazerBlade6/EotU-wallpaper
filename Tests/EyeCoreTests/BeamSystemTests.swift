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

/// A system on `settings` with one beam at `speed` on route 0 of `routes`, its head at the route's
/// start.
private func oneBeam(_ settings: BeamSettings = BeamSettings(), speed: Float = 0.15, routes: [MazeRoute]) -> BeamSystem {
    var system = BeamSystem(seed: 1, settings: settings)
    system.launch(1, speed: speed, routes: BeamRoutes([routes[0]]))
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

@Test func aBeamIsLaunchedAtItsRoutesStartAndItsHeadMovesAtItsOwnSpeed() {
    let routes = [straightRoute()]
    var system = oneBeam(routes: routes)
    #expect(system.count == 1)
    #expect(system.beams[0].route == 0 && system.beams[0].head == 0 && system.beams[0].speed == 0.15)
    // At the start it has no length, so nothing is drawn.
    #expect(system.segments(routes: routes).isEmpty)

    system.advance(by: 0.2, routes: routes)
    #expect(near(system.beams[0].head, 0.15 * 0.2))
    system.advance(by: 0.1, routes: routes)
    #expect(near(system.beams[0].head, 0.15 * 0.3))

    // A beam launched later at another speed keeps its own, and the first keeps its.
    system.launch(1, speed: 0.5, routes: BeamRoutes(routes))
    #expect(system.count == 2)
    system.advance(by: 0.1, routes: routes)
    #expect(near(system.beams[0].head, 0.15 * 0.4))
    #expect(near(system.beams[1].head, 0.05))
    #expect(system.beams.map(\.speed) == [0.15, 0.5])
}

@Test func theSegmentsCoverTheStretchFromTailToHeadJoinedEndToEnd() {
    let routes = [straightRoute()]
    var system = oneBeam(BeamSettings(tailLength: 0.03), speed: 1, routes: routes)
    system.advance(by: 0.0537, routes: routes)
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
    system.advance(by: 0.001, routes: routes)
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
    var system = oneBeam(BeamSettings(tailLength: 0.02), speed: 1, routes: [route])
    system.advance(by: 0.035, routes: [route])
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
    var system = oneBeam(BeamSettings(tailLength: 0.1), speed: 1, routes: routes)
    system.advance(by: 0.2, routes: routes)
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
    var system = oneBeam(BeamSettings(tailLength: 0.5), speed: 1, routes: routes)
    system.advance(by: 0.6037, routes: routes)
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
    system.advance(by: 0.0004, routes: routes)
    let moved = Set(system.segments(routes: routes).dropLast().map(\.head.x))
    #expect(cuts.intersection(moved).count >= cuts.count - 1)
}

// MARK: - The exit

@Test func theBeamFadesOutBeyondItsOpeningAndIsRemovedOnceItsTailHasPassed() {
    // The exit leg starts at 0.6; the beam is gone at 0.6 + 0.2.
    let routes = [straightRoute(exitIndex: 60)]
    let settings = BeamSettings(tailLength: 0.1, exitReach: 0.2)
    var system = oneBeam(settings, speed: 1, routes: routes)
    #expect(near(system.exitStart(of: routes[0]), 0.6))
    #expect(near(system.end(of: routes[0]), 0.8))

    // Before the opening, no fade.
    system.advance(by: 0.55, routes: routes)
    var head = system.beams[0].head
    for segment in system.segments(routes: routes) {
        let middle = 0.5 * (segment.head.x + segment.tail.x) - 0.1
        #expect(near(segment.brightness, profile((head - middle) / 0.1), within: 1e-4))
    }

    // Across the exit: the profile times a smoothstep down from 1 at the opening to 0 at the end.
    system.advance(by: 0.2, routes: routes)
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
    system.advance(by: 0.1, routes: routes)
    head = system.beams[0].head
    #expect(head - 0.1 < 0.8)
    for segment in system.segments(routes: routes) {
        let middle = 0.5 * (segment.head.x + segment.tail.x) - 0.1
        #expect(middle < 0.8)
    }
    system.advance(by: 0.04, routes: routes)
    #expect(system.count == 1)
    system.advance(by: 0.02, routes: routes)
    #expect(system.count == 0)
}

@Test func withAnExitReachOfZeroTheBeamIsGoneAtTheOpening() {
    let routes = [straightRoute(exitIndex: 30)]
    var system = oneBeam(BeamSettings(tailLength: 0.1, exitReach: 0), speed: 1, routes: routes)
    #expect(system.end(of: routes[0]) == system.exitStart(of: routes[0]))
    system.advance(by: 0.35, routes: routes)
    let segments = system.segments(routes: routes)
    #expect(!segments.isEmpty)
    for segment in segments {
        // No segment beyond the opening is drawn; those before it are not faded.
        let middle = 0.5 * (segment.head.x + segment.tail.x) - 0.1
        #expect(middle < 0.3)
        #expect(near(segment.brightness, profile((0.35 - middle) / 0.1), within: 1e-4))
    }
    // Removed once its tail has passed the opening.
    system.advance(by: 0.049, routes: routes)
    #expect(system.count == 1)
    system.advance(by: 0.002, routes: routes)
    #expect(system.count == 0)
}

@Test func aBeamEndsNoLaterThanItsRoute() {
    // An exit leg of 0.1, shorter than the reach of 0.25.
    let routes = [straightRoute(count: 41, exitIndex: 30)]
    var system = oneBeam(BeamSettings(tailLength: 0.05, exitReach: 0.25), speed: 1, routes: routes)
    #expect(near(system.end(of: routes[0]), 0.4))
    system.advance(by: 0.43, routes: routes)
    // The stretch stops at the route's end.
    let segments = system.segments(routes: routes)
    #expect(segments.allSatisfy { $0.head.x <= 0.5 + 1e-5 })
    system.advance(by: 0.03, routes: routes)
    #expect(system.count == 0)
}

// MARK: - Launching

@Test func aLaunchRespectsTheCountAndNoMoreThanFortyEightBeamsAreAlive() {
    let routes = BeamRoutes([straightRoute(count: 1001)])
    var system = BeamSystem(seed: 1)
    #expect(BeamSystem.hardCap == 48)
    system.launch(5, speed: 0.1, routes: routes)
    #expect(system.count == 5)
    #expect(system.beams.allSatisfy { $0.head == 0 && $0.speed == 0.1 && $0.route == 0 })
    system.launch(0, speed: 0.1, routes: routes)
    system.launch(-3, speed: 0.1, routes: routes)
    #expect(system.count == 5)
    system.launch(100, speed: 0.1, routes: routes)
    #expect(system.count == 48)
    system.launch(1, speed: 0.1, routes: routes)
    #expect(system.count == 48)
}

@Test func aBadSpeedOrNoRoutesLaunchNothingAndDrawNothing() {
    let routes = BeamRoutes([straightRoute(count: 1001), straightRoute(count: 1001, y: 0.1)])
    let before = BeamSystem(seed: 1)
    for speed in [Float(0), -1, .nan, .infinity, -.infinity] {
        var system = before
        system.launch(3, speed: speed, routes: routes)
        #expect(system == before, "\(speed)")
    }
    var system = before
    system.launch(3, speed: 0.1, routes: BeamRoutes())
    #expect(system == before)
}

@Test func advanceMovesTheBeamsAndLaunchesNone() {
    let routes = [straightRoute(count: 1001)]
    var system = BeamSystem(seed: 1)
    for _ in 0 ..< 60 {
        system.advance(by: 1.0 / 60, routes: routes)
    }
    #expect(system.count == 0)
    system.launch(3, speed: 0.01, routes: BeamRoutes(routes))
    for _ in 0 ..< 60 {
        system.advance(by: 1.0 / 60, routes: routes)
        #expect(system.count == 3)
    }
    #expect(system.beams.allSatisfy { near($0.head, 0.01, within: 1e-5) })
}

@Test func aBadStepMovesNoBeam() {
    let routes = [straightRoute(count: 1001)]
    var system = BeamSystem(seed: 1)
    system.launch(2, speed: 0.15, routes: BeamRoutes(routes))
    system.advance(by: 1, routes: routes)
    let before = system
    for step in [Float(0), -1, .nan, .infinity] {
        system.advance(by: step, routes: routes)
        #expect(system == before, "\(step)")
    }
}

@Test func aBeamWhoseRouteIsNotGivenIsRemoved() {
    let routes = [straightRoute(count: 1001), straightRoute(count: 1001, y: 0.1), straightRoute(count: 1001, y: 0.2)]
    var system = BeamSystem(seed: 1)
    system.launch(20, speed: 0.001, routes: BeamRoutes(routes))
    #expect(system.count == 20)
    #expect(Set(system.beams.map(\.route)).count == 3)
    let onFirst = system.beams.filter { $0.route == 0 }.count
    system.advance(by: 0.01, routes: [routes[0]])
    #expect(system.count == onFirst)
    #expect(system.beams.allSatisfy { $0.route == 0 })
    #expect(system.segments(routes: [routes[0]]).count > 0)
    // A route no longer given is not drawn either.
    #expect(BeamSystem(seed: 1).segments(routes: []).isEmpty)
    // With no routes at all every beam is removed.
    system.advance(by: 0.01, routes: [])
    #expect(system.count == 0)
}

@Test func removeAllRemovesEveryBeam() {
    let routes = [straightRoute(count: 1001)]
    var system = BeamSystem(seed: 1)
    system.launch(3, speed: 0.1, routes: BeamRoutes(routes))
    system.advance(by: 0.5, routes: routes)
    #expect(system.count == 3)
    system.removeAll()
    #expect(system.count == 0)
    #expect(system.segments(routes: routes).isEmpty)
}

// MARK: - The routes' shared starts

/// A route of `count` points `spacing` apart that runs along +x from (0.1, 0) for `trunk` points and
/// then turns to run along +y at a height `turn` above the axis per point, from its last trunk point.
private func forkedRoute(trunk: Int, count: Int = 101, spacing: Float = 0.01, turn: Float = 1) -> MazeRoute {
    MazeRoute(
        points: (0 ..< count).map { k in
            k < trunk
                ? SIMD2(0.1 + Float(k) * spacing, 0)
                : SIMD2(0.1 + Float(trunk - 1) * spacing, turn * Float(k - trunk + 1) * spacing)
        },
        spacing: spacing,
        exitIndex: 60,
        opening: 0,
        isAlternative: false
    )
}

@Test func routesWithIdenticalStartsThatPartShareTheirStartUpToWhereTheyPart() {
    let straight = straightRoute()
    // The same first 21 points, 0.2 eye radii, then up.
    let forked = forkedRoute(trunk: 21)
    #expect(near(BeamRoutes.shared(straight, forked), 0.2))
    #expect(BeamRoutes.shared(straight, forked) == BeamRoutes.shared(forked, straight))
    // Two forks off one trunk, turning the other ways, share the trunk too.
    let down = forkedRoute(trunk: 21, turn: -1)
    #expect(near(BeamRoutes.shared(forked, down), 0.2))
    #expect(near(BeamRoutes.sharedReach, 4 / 930))
}

@Test func routesThatNeverTouchShareNothing() {
    let first = straightRoute()
    let second = straightRoute(y: 0.1)
    #expect(BeamRoutes.shared(first, second) == 0)
    // Within the reach the points count as shared, beyond it they do not.
    let near = straightRoute(y: 3 / 930)
    let apart = straightRoute(y: 5 / 930)
    #expect(BeamRoutes.shared(first, near) == first.length)
    #expect(BeamRoutes.shared(first, apart) == 0)
}

@Test func aRouteSharesItsWholeSelfAndTheTableHoldsEveryPair() {
    let routes = [straightRoute(), forkedRoute(trunk: 21), straightRoute(y: 0.1), forkedRoute(trunk: 41, count: 81)]
    let table = BeamRoutes(routes)
    #expect(table.count == 4)
    #expect(table.routes == routes)
    for a in routes.indices {
        #expect(table.shared(a, a) == routes[a].length)
        #expect(BeamRoutes.shared(routes[a], routes[a]) == routes[a].length)
        for b in routes.indices where b != a {
            #expect(table.shared(a, b) == BeamRoutes.shared(routes[a], routes[b]))
            #expect(table.shared(a, b) == table.shared(b, a))
        }
    }
    #expect(near(table.shared(0, 3), 0.4))
    #expect(near(table.shared(1, 3), 0.2))
    #expect(table.shared(2, 0) == 0)
}

// MARK: - The choice of route

/// The route indices a generator seeded with `seed` draws, `BeamSystem.candidateCount` for each beam,
/// for `beams` beams, among `count` routes.
private func candidates(seed: UInt64, beams: Int, count: Int) -> [[Int]] {
    var generator = SeededGenerator(seed: seed)
    return (0 ..< beams).map { _ in
        (0 ..< BeamSystem.candidateCount).map { _ in Int(((generator.next() >> 32) * UInt64(count)) >> 32) }
    }
}

@Test func withNoBeamAliveTheFirstCandidateDrawnIsChosen() {
    let routes = BeamRoutes((0 ..< 10).map { straightRoute(count: 1001, y: Float($0) * 0.05) })
    for seed in UInt64(1) ... 20 {
        var system = BeamSystem(seed: seed)
        system.launch(1, speed: 0.1, routes: routes)
        #expect(system.beams.map(\.route) == [candidates(seed: seed, beams: 1, count: 10)[0][0]], "seed \(seed)")
    }
}

/// Six routes along one trunk of 0.5 eye radii that then part, and four on their own.
private let trunkAndOthers: [MazeRoute] =
    (0 ..< 6).map { forkedRoute(trunk: 51, turn: Float($0) - 2.5) }
        + (0 ..< 4).map { straightRoute(y: 0.1 + Float($0) * 0.1) }

@Test func theNextBeamTakesARouteThatDoesNotShareTheLastOnesTrunkWhenOneIsDrawn() {
    let routes = BeamRoutes(trunkAndOthers)
    func onTrunk(_ route: Int) -> Bool { route < 6 }
    var trunkThenOther = 0
    for seed in UInt64(1) ... 200 {
        var system = BeamSystem(seed: seed)
        system.launch(2, speed: 0.1, routes: routes)
        let drawn = candidates(seed: seed, beams: 2, count: 10)
        let first = drawn[0][0]
        #expect(system.beams[0].route == first)
        // The candidate whose stretch shared with the first beam is shortest, the first drawn of
        // equals: with the first on the trunk, any route off it; with the first on its own, any other.
        let ahead = drawn[1].map { routes.shared($0, first) }
        let expected = drawn[1][ahead.firstIndex(of: ahead.min()!)!]
        #expect(system.beams[1].route == expected, "seed \(seed)")
        if onTrunk(first), drawn[1].contains(where: { !onTrunk($0) }) {
            #expect(!onTrunk(system.beams[1].route), "seed \(seed)")
            trunkThenOther += 1
        }
        if !onTrunk(first), drawn[1].contains(where: { $0 != first }) {
            #expect(system.beams[1].route != first, "seed \(seed)")
        }
    }
    #expect(trunkThenOther > 50)
}

@Test func eachBeamOfABurstCountsTheOnesLaunchedBeforeIt() {
    // A burst of four: each beam's route is the candidate whose stretch shared with the beams already
    // launched in the burst, all with their heads at the start, is shortest, the first drawn of equals.
    let routes = BeamRoutes(trunkAndOthers)
    for seed in UInt64(1) ... 200 {
        var system = BeamSystem(seed: seed)
        system.launch(4, speed: 0.1, routes: routes)
        var chosen: [Int] = []
        for drawn in candidates(seed: seed, beams: 4, count: 10) {
            let ahead = drawn.map { candidate in chosen.map { routes.shared(candidate, $0) }.max() ?? 0 }
            chosen.append(drawn[ahead.firstIndex(of: ahead.min()!)!])
        }
        #expect(system.beams.map(\.route) == chosen, "seed \(seed)")
        // The burst spreads: its four beams take at least three routes.
        #expect(Set(system.beams.map(\.route)).count >= 3, "seed \(seed)")
    }
}

@Test func aTrunkIsFreeAgainOnceTheBeamOnItHasPassedIt() {
    let routes = BeamRoutes(Array(trunkAndOthers.prefix(6)))
    for seed in UInt64(1) ... 50 {
        var system = BeamSystem(seed: seed)
        system.launch(1, speed: 1, routes: routes)
        // Past the trunk, 0.5 eye radii, but not yet gone.
        system.advance(by: 0.55, routes: routes.routes)
        #expect(system.count == 1)
        let first = system.beams[0].route
        system.launch(1, speed: 1, routes: routes)
        // Every other route is as good, so the first drawn that is not the first beam's is chosen.
        let drawn = candidates(seed: seed, beams: 2, count: 6)[1]
        let expected = drawn.first(where: { $0 != first }) ?? first
        #expect(system.beams[1].route == expected, "seed \(seed)")
    }
}

@Test func theSameSeedGivesTheSameBeams() {
    let routes = BeamRoutes((0 ..< 10).map { straightRoute(count: 1001, y: Float($0) * 0.05) })
    func run(seed: UInt64) -> BeamSystem {
        var system = BeamSystem(seed: seed)
        for index in 0 ..< 20 {
            system.launch(index % 3, speed: 0.01 * Float(index + 1), routes: routes)
            system.advance(by: 0.125, routes: routes.routes)
        }
        return system
    }
    let first = run(seed: 5)
    #expect(first.count == 19)
    #expect(first == run(seed: 5))
    #expect(first.segments(routes: routes.routes) == run(seed: 5).segments(routes: routes.routes))
    #expect(first.beams.map(\.route) != run(seed: 6).beams.map(\.route))
    let chosen = Set(first.beams.map(\.route))
    #expect(chosen.count >= 5)
    #expect(chosen.allSatisfy { (0 ..< 10).contains($0) })
}

@Test func tuningGivesTheBeamsSettings() {
    #expect(Tuning.defaults.beamSettings == BeamSettings())
    var tuning = Tuning.defaults
    tuning.beamTail = 0.2
    tuning.beamExitReach = 0
    tuning.beamWidth = 0.01
    #expect(tuning.beamSettings == BeamSettings(tailLength: 0.2, exitReach: 0, width: 0.01))
    // Out of range, the settings are the clamped values.
    tuning.beamTail = 5
    #expect(tuning.beamSettings.tailLength == 0.5)
}
