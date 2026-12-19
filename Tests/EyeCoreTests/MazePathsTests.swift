import EyeCore
import Foundation
import Testing

// Each maze is a square mask of `size` pixels with the eye's centre at the centre of pixel
// (size / 2, size / 2), so a pixel's offset from that pixel is its centre's offset from the eye's
// centre, in source pixels, with y down. A wall is a covered annulus about the centre; the channels
// are cut through it.

/// A `size` x `size` mask, a pixel covered where `covered(dx, dy)` holds for its offset from the
/// centre pixel.
private func maze(size: Int, covered: (Int, Int) -> Bool) -> AlphaMask {
    var values = [UInt8](repeating: 0, count: size * size)
    for y in 0 ..< size {
        for x in 0 ..< size where covered(x - size / 2, y - size / 2) {
            values[y * size + x] = 255
        }
    }
    return AlphaMask(width: size, height: size, coverage: values)
}

/// The geometry of a `size` x `size` maze, its centre at the centre of the middle pixel.
private func geometry(size: Int, hole: Float, rim: Float, radius: Float) -> ArtGeometry {
    let middle = Float(size / 2) + 0.5
    return ArtGeometry(
        width: size, height: size, centre: SIMD2(middle, middle), radius: radius, holeRadius: hole, rimRadius: rim
    )
}

/// Whether a pixel at offset (dx, dy) from the centre pixel lies in the wall annulus from `inner`
/// to `outer`.
private func inWall(_ dx: Int, _ dy: Int, _ inner: Float, _ outer: Float) -> Bool {
    let r = Float(dx * dx + dy * dy).squareRoot()
    return r >= inner && r <= outer
}

/// A point of a route, in eye units, back in source pixels.
private func source(of point: SIMD2<Float>, _ geometry: ArtGeometry) -> SIMD2<Float> {
    geometry.centre + SIMD2(point.x, -point.y) * geometry.radius
}

/// The distance of a point of a route, in eye units, from the eye's centre, in source pixels.
private func radius(of point: SIMD2<Float>, _ geometry: ArtGeometry) -> Float {
    (point * point).sum().squareRoot() * geometry.radius
}

/// The routes through `mask`, with its own field.
private func routes(_ mask: AlphaMask, _ geometry: ArtGeometry) -> [MazeRoute] {
    MazePaths.routes(in: mask, field: DistanceField(mask: mask), geometry: geometry)
}

/// Checks what every route must be: on the channels, evenly spaced, from the hole's radius, with its
/// exit leg where it should be.
///
/// The spacing is the route's length over a whole number of steps, the number nearest to a
/// `pointSpacing` each, so it is within 1 / (count - 1) pixels of `pointSpacing`. Successive points
/// are a spacing apart along the route, so no further apart than that in a straight line; and no
/// nearer than a spacing over √2, the straight-line distance across the sharpest corner a route can
/// turn, a right angle, which the smoothing only rounds. A float's rounding is allowed on top.
private func expectWellFormed(
    _ routes: [MazeRoute],
    _ mask: AlphaMask,
    _ geometry: ArtGeometry,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    for (k, route) in routes.enumerated() {
        let count = route.points.count
        guard count >= 2 else {
            Issue.record("route \(k) has \(count) points", sourceLocation: sourceLocation)
            continue
        }
        let spacing = route.spacing * geometry.radius
        #expect(
            abs(spacing - MazePaths.pointSpacing) <= 1 / Float(count - 1) + 1e-4,
            "route \(k): spacing \(spacing)",
            sourceLocation: sourceLocation
        )
        for (a, b) in zip(route.points, route.points.dropFirst()) {
            let gap = ((a - b) * (a - b)).sum().squareRoot() * geometry.radius
            #expect(
                gap <= spacing * (1 + 1e-4) && gap >= spacing / Float(2).squareRoot() * (1 - 1e-4),
                "route \(k): points \(gap) apart, spacing \(spacing)",
                sourceLocation: sourceLocation
            )
        }
        for point in route.points {
            let pixel = source(of: point, geometry)
            let x = Int(pixel.x.rounded(.down))
            let y = Int(pixel.y.rounded(.down))
            let onChannel = (0 ..< mask.width).contains(x) && (0 ..< mask.height).contains(y)
                && mask.coverage[y * mask.width + x] < SpokePoints.coverageThreshold
            #expect(onChannel, "route \(k): point at \(pixel) is off the channels", sourceLocation: sourceLocation)
        }

        // It starts where it crosses the hole's radius: the first pixel's centre outside it.
        let first = radius(of: route.points[0], geometry)
        #expect(
            first >= geometry.holeRadius && first <= geometry.holeRadius + spacing,
            "route \(k) starts at \(first)",
            sourceLocation: sourceLocation
        )
        // The points before the exit leg are in the maze, within the search's reach; the leg begins
        // at the opening, on the rim circle, give or take a spacing and the smoothing of the corner.
        guard (1 ..< count).contains(route.exitIndex) else {
            Issue.record("route \(k): exit index \(route.exitIndex) of \(count)", sourceLocation: sourceLocation)
            continue
        }
        for point in route.points[..<route.exitIndex] {
            #expect(
                radius(of: point, geometry) <= geometry.rimRadius + MazePaths.searchMargin,
                "route \(k)",
                sourceLocation: sourceLocation
            )
        }
        let exit = radius(of: route.points[route.exitIndex], geometry)
        #expect(abs(exit - geometry.rimRadius) <= 3, "route \(k) leaves at \(exit)", sourceLocation: sourceLocation)
        // Past the reach of the smoothing, the leg is straight.
        let straight = route.exitIndex + MazePaths.smoothingHalfWidth
        if straight < count - 1 {
            let from = source(of: route.points[straight], geometry)
            let to = source(of: route.points[count - 1], geometry)
            let along = (to - from) / ((to - from) * (to - from)).sum().squareRoot()
            for point in route.points[straight...] {
                let offset = source(of: point, geometry) - from
                let across = abs(offset.x * along.y - offset.y * along.x)
                #expect(across <= 0.01, "route \(k): \(across) off its leg", sourceLocation: sourceLocation)
            }
        }
    }
}

// MARK: The mazes

// One straight radial corridor, five pixels wide, to the right through a ring wall.
private let corridorGeometry = geometry(size: 120, hole: 8, rim: 24, radius: 56)
private let corridor = maze(size: 120) { dx, dy in
    inWall(dx, dy, 12, 32) && !(dx > 0 && abs(dy) <= 2)
}

@Test func aStraightCorridorGivesOneRouteDownItsMiddle() throws {
    let found = routes(corridor, corridorGeometry)
    try #require(found.count == 1)
    let route = found[0]
    #expect(route.opening == 0)
    #expect(!route.isAlternative)
    expectWellFormed(found, corridor, corridorGeometry)

    for point in route.points {
        let pixel = source(of: point, corridorGeometry)
        // To the right of the centre, within a pixel of the corridor's middle row.
        #expect(pixel.x > corridorGeometry.centre.x)
        #expect(abs(pixel.y - corridorGeometry.centre.y) <= 1, "\(pixel)")
    }
    // The leg runs radially, along the corridor's middle, to the geometry's radius.
    for point in route.points[route.exitIndex...] {
        #expect(abs(point.y) * corridorGeometry.radius <= 1e-3, "\(point)")
    }
    let end = radius(of: route.points[route.points.count - 1], corridorGeometry)
    #expect(abs(end - corridorGeometry.radius) <= 1e-3, "ends at \(end)")
}

@Test func aForkGivesARouteToEachOfItsOpenings() {
    // A stem to the right, a cross-bar, and two branches out to the right above and below.
    let mask = maze(size: 160) { dx, dy in
        guard inWall(dx, dy, 12, 40) else { return false }
        let stem = (0 ... 20).contains(dx) && abs(dy) <= 2
        let bar = (16 ... 20).contains(dx) && abs(dy) <= 10
        let branch = dx >= 16 && (6 ... 10).contains(abs(dy))
        return !(stem || bar || branch)
    }
    let geometry = geometry(size: 160, hole: 8, rim: 32, radius: 75)
    let found = routes(mask, geometry)
    #expect(found.count == 2)
    #expect(found.allSatisfy { !$0.isAlternative })
    #expect(Set(found.map(\.opening)).count == 2)
    // One leaves above the centre and one below.
    #expect(Set(found.map { $0.points[$0.points.count - 1].y > 0 }) == [true, false])
    expectWellFormed(found, mask, geometry)
}

// A stem to the right into a loop, a rectangle of channels, and on from its far side to the rim:
// two ways round the loop to the one opening.
private let loopGeometry = geometry(size: 200, hole: 8, rim: 36, radius: 90)
private let loop = maze(size: 200) { dx, dy in
    guard inWall(dx, dy, 12, 46) else { return false }
    let stem = (0 ... 14).contains(dx) && abs(dy) <= 2
    let bars = ((10 ... 14).contains(dx) || (26 ... 30).contains(dx)) && abs(dy) <= 18
    let arms = (10 ... 30).contains(dx) && (14 ... 18).contains(abs(dy))
    let exit = dx >= 26 && abs(dy) <= 2
    return !(stem || bars || arms || exit)
}

@Test func aLoopGivesASecondRouteToItsOpening() throws {
    let found = routes(loop, loopGeometry)
    try #require(found.count == 2)
    #expect(!found[0].isAlternative)
    #expect(found[1].isAlternative)
    #expect(found[0].opening == found[1].opening)
    // They go round opposite sides of the loop: one above the centre and one below.
    func side(_ route: MazeRoute) -> Float {
        route.points.map(\.y).max(by: { abs($0) < abs($1) }) ?? 0
    }
    #expect(side(found[0]) * side(found[1]) < 0)
    #expect(abs(side(found[0])) * loopGeometry.radius > 14)
    expectWellFormed(found, loop, loopGeometry)
}

@Test func anOpeningTheHoleCannotReachHasNoRoute() {
    // A corridor to the right from the hole, and one to the left that starts beyond the wall's
    // inside edge, so it reaches the rim but not the hole.
    let mask = maze(size: 120) { dx, dy in
        inWall(dx, dy, 12, 32) && !((dx > 0 || dx <= -18) && abs(dy) <= 2)
    }
    let found = routes(mask, corridorGeometry)
    #expect(found.count == 1)
    // The rim circle is walked from angle 0, where the right-hand opening is, so it is the first.
    #expect(found.first?.opening == 0)
    #expect(found.allSatisfy { route in route.points.allSatisfy { $0.x > 0 } })
    expectWellFormed(found, mask, corridorGeometry)
}

@Test func aBlockInTheWayTurnsTheExitLeg() throws {
    // The straight corridor, with a covered block 14 pixels beyond its opening, straight ahead.
    let mask = maze(size: 120) { dx, dy in
        (inWall(dx, dy, 12, 32) && !(dx > 0 && abs(dy) <= 2)) || ((38 ... 44).contains(dx) && abs(dy) <= 1)
    }
    let found = routes(mask, corridorGeometry)
    try #require(found.count == 1)
    let route = found[0]
    expectWellFormed(found, mask, corridorGeometry)

    // The leg is turned off radial by more than the 4 degrees it takes to miss the block's far
    // corner, and by no more than the largest turn.
    let count = route.points.count
    let direction = route.points[count - 1] - route.points[count - 2]
    let turn = abs(atan2(direction.y, direction.x)) * 180 / .pi
    #expect(turn > 4 && turn <= Float(MazePaths.largestTurn) + 0.5, "turned \(turn) degrees")
    // It runs on past the block, clear of it: every point of it, and the line between them, misses.
    let end = radius(of: route.points[count - 1], corridorGeometry)
    #expect(end > 45, "ends at \(end)")
    for (a, b) in zip(route.points[route.exitIndex...], route.points[(route.exitIndex + 1)...]) {
        for s in 0 ... 20 {
            let pixel = source(of: a + (b - a) * (Float(s) / 20), corridorGeometry)
            let x = Int(pixel.x.rounded(.down))
            let y = Int(pixel.y.rounded(.down))
            #expect(mask.coverage[y * 120 + x] == 0, "crosses a covered pixel at \(pixel)")
        }
    }
}

@Test func theSameMazeAlwaysGivesTheSameRoutes() {
    let first = routes(loop, loopGeometry)
    let second = routes(loop, loopGeometry)
    #expect(!first.isEmpty)
    #expect(first == second)
}

@Test func degenerateInputsGiveNoRoutes() {
    let field = DistanceField(mask: corridor)
    func found(_ change: (inout ArtGeometry) -> Void) -> [MazeRoute] {
        var geometry = corridorGeometry
        change(&geometry)
        return MazePaths.routes(in: corridor, field: field, geometry: geometry)
    }
    #expect(!found { _ in }.isEmpty)
    for bad: Float in [0, -1, .nan, .infinity] {
        #expect(found { $0.radius = bad }.isEmpty, "radius \(bad)")
        #expect(found { $0.rimRadius = bad }.isEmpty, "rim radius \(bad)")
        #expect(found { $0.holeRadius = bad }.isEmpty, "hole radius \(bad)")
    }
    #expect(found { $0.centre.x = .nan }.isEmpty)
    #expect(found { $0.centre.y = .infinity }.isEmpty)
    // A rim no further out than the hole.
    #expect(found { $0.rimRadius = $0.holeRadius }.isEmpty)
    // A mask and a field of different sizes.
    let smaller = maze(size: 119) { _, _ in false }
    #expect(MazePaths.routes(in: corridor, field: DistanceField(mask: smaller), geometry: corridorGeometry).isEmpty)
    // No channel at all, and a ring wall with no opening in it.
    #expect(routes(maze(size: 120) { _, _ in true }, corridorGeometry).isEmpty)
    #expect(routes(maze(size: 120) { dx, dy in inWall(dx, dy, 12, 32) }, corridorGeometry).isEmpty)
    // An empty mask.
    let empty = AlphaMask(width: 0, height: 0, coverage: [])
    #expect(MazePaths.routes(in: empty, field: DistanceField(mask: empty), geometry: corridorGeometry).isEmpty)
}

@Test func noMoreThanTheLimitOfRoutesAreKept() {
    // An open disc inside a wall cut into 120 equal sectors, every other one open: 60 openings, each
    // reached straight from the hole, more than the limit.
    let mask = maze(size: 280) { dx, dy in
        guard inWall(dx, dy, 56, 64) else { return false }
        var angle = atan2(Double(dy), Double(dx))
        if angle < 0 { angle += 2 * .pi }
        return Int(angle / (2 * .pi) * 120) % 2 == 0
    }
    let geometry = geometry(size: 280, hole: 8, rim: 60, radius: 130)
    let found = routes(mask, geometry)
    #expect(MazePaths.routeLimit == 48)
    #expect(found.count == MazePaths.routeLimit)
    // The first routes come in the openings' order, so the first 48 openings are kept.
    #expect(found.allSatisfy { !$0.isAlternative })
    #expect(found.map(\.opening) == Array(0 ..< MazePaths.routeLimit))
    expectWellFormed(found, mask, geometry)
}
