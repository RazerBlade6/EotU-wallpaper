import Dispatch
import Foundation

/// One way out of the eye's maze: from the central hole along the channels between the walls, out
/// through an opening in the rim, and straight on beyond it.
///
/// The points are in eye units, as `SpokePoints` defines them: relative to the geometry's centre,
/// divided by its `radius`, with x to the right and y up. They run from where the route crosses the
/// hole's radius to the end of its exit leg, `spacing` apart along the route, so the route's length
/// is `spacing * (points.count - 1)`.
public struct MazeRoute: Sendable, Equatable {
    /// The route's points in eye units, evenly spaced along it, the hole's end first.
    public var points: [SIMD2<Float>]
    /// The distance along the route between successive points, in eye units.
    public var spacing: Float
    /// The index of the first point of the straight exit leg. The points before it are in the maze.
    public var exitIndex: Int
    /// Which opening in the rim the route leaves by, counted round the rim circle from the first one
    /// found: the two routes to one opening share it.
    public var opening: Int
    /// Whether this is the second route to its opening, the one found by keeping away from the first.
    public var isAlternative: Bool

    public init(points: [SIMD2<Float>], spacing: Float, exitIndex: Int, opening: Int, isAlternative: Bool) {
        self.points = points
        self.spacing = spacing
        self.exitIndex = exitIndex
        self.opening = opening
        self.isAlternative = isAlternative
    }

    /// The route's length along its points, in eye units.
    public var length: Float {
        spacing * Float(max(points.count - 1, 0))
    }
}

/// The routes through the eye's maze, which the beams of light travel along.
///
/// Between the hole and the rim the eye forms a maze: its walls are the covered pixels of the
/// stencil, and its channels the pixels with coverage below `SpokePoints.coverageThreshold`. A
/// search over the pixel grid from the hole finds, for every opening in the rim, the route there
/// that keeps best to the middle of the channels; a second search, kept away from that route, finds
/// another way to the same opening where there is one. Each route then leaves its opening by a
/// straight leg, and is smoothed and resampled evenly.
///
/// Everything is deterministic: the same mask, field and geometry always give the same routes. All
/// lengths below are in source pixels.
public enum MazePaths {
    /// The most routes `routes(in:field:geometry:)` returns.
    public static let routeLimit = 48

    /// How far beyond the rim radius the search may go: a channel may bend out past the rim circle
    /// and back before it leaves.
    public static let searchMargin: Float = 2

    /// The channel pixels within this fraction of the hole's radius of the centre are where every
    /// route may begin, at no cost.
    public static let sourceFraction: Float = 0.8

    /// How strongly the search keeps to the middle of the channels. A step of length L into a pixel
    /// whose distance to the eye's edge is d costs `L * (1 + (centring / max(d, leastClearance))^2)`,
    /// so a step beside a wall costs many times one down the middle.
    public static let centring: Float = 3

    /// The least distance to the edge the step cost counts, so a pixel at or past the edge does not
    /// cost without bound.
    public static let leastClearance: Float = 0.5

    /// The number of steps the rim circle is walked in to find the openings: 7200, a twentieth of a
    /// degree each, under a tenth of a pixel apart at the rim of the real artwork.
    public static let openingSteps = 7200

    /// How near a pixel must be to a first route, in x and in y, for the second search to keep away
    /// from it, and for a second route's pixel to count as shared with the first.
    public static let avoidanceReach = 4

    /// What the second search multiplies the cost of a step into a pixel near the first route by.
    public static let avoidanceFactor: Float = 6

    /// A second route is kept only if less than this fraction of its pixels are near its first route.
    public static let mostShared: Float = 0.5

    /// A second route is kept only if it is no longer than this many times its first route.
    public static let longestDetour: Float = 2.5

    /// The largest turn from radial the exit leg may take to find its way clear, in degrees, tried a
    /// degree at a time.
    public static let largestTurn = 20

    /// How far short of a covered pixel, or of the image's edge, the exit leg stops.
    public static let exitMargin: Float = 4

    /// Half the width of the moving average that smooths a route's staircase of pixels, in points
    /// along it: each point becomes the mean of itself and up to this many on either side.
    public static let smoothingHalfWidth = 6

    /// The distance along a route between its points, before it is stretched a little to fit the
    /// route's length a whole number of times.
    public static let pointSpacing: Float = 2

    /// The routes through the maze of `mask`, laid out as `geometry`, at most `routeLimit` of them.
    ///
    /// `field` is the mask's distance field, which keeps the routes to the middle of the channels.
    /// The first route to every opening the hole can reach comes first, in the order of the
    /// openings round the rim circle; then the second routes, those sharing least with their first
    /// route first, until there are `routeLimit` in all.
    ///
    /// There are no routes if the geometry's radius, rim radius or hole radius is not above 0 and
    /// finite, if the rim is not beyond the hole, if the mask and the field differ in size, or if
    /// the mask has no channel from the hole to an opening in the rim.
    public static func routes(in mask: AlphaMask, field: DistanceField, geometry: ArtGeometry) -> [MazeRoute] {
        guard let grid = Grid(mask: mask, field: field, geometry: geometry) else { return [] }
        let search = grid.search(avoiding: nil, until: nil)

        var firsts: [Found] = []
        for (opening, run) in grid.openings().enumerated() {
            guard let end = grid.endPoint(of: run, costs: search.cost) else { continue }
            let path = grid.trace(search.previous, from: end)
            firsts.append(Found(opening: opening, end: end, path: path, isAlternative: false, shared: 0))
        }
        // With as many first routes as can be kept, no second route would be.
        let seconds = firsts.count < routeLimit ? grid.secondRoutes(after: firsts) : []
        let ordered = firsts + seconds.sorted { ($0.shared, $0.opening) < ($1.shared, $1.opening) }

        var legs: [Int: [SIMD2<Double>]] = [:]
        var routes: [MazeRoute] = []
        for found in ordered where routes.count < routeLimit {
            let leg = legs[found.opening] ?? grid.exitLeg(from: found.end)
            legs[found.opening] = leg
            if let route = grid.route(found, leg: leg) {
                routes.append(route)
            }
        }
        return routes
    }
}

/// A route found on the pixel grid, before its exit leg, smoothing and resampling.
private struct Found: Sendable {
    var opening: Int
    /// The local index of the route's end point, in its opening.
    var end: Int32
    /// The route's pixels as local indices, from where the search began to `end`.
    var path: [Int32]
    var isAlternative: Bool
    /// The fraction of the route's pixels near its first route: 0 for a first route.
    var shared: Float
}

/// The costs and the steps back that a search leaves.
private struct Search {
    /// The least cost of reaching each pixel; infinite where it was not reached.
    var cost: [Float]
    /// The pixel each pixel was reached from, or -1.
    var previous: [Int32]
}

/// How a straight line from an opening runs clear of the eye.
private struct ClearRun {
    enum Stop {
        case covered
        case edge
        case radius
    }

    /// How far the line runs before it stops.
    var length: Double
    var stop: Stop

    /// Whether the line runs clear of the eye altogether, to the image's edge or the geometry's radius.
    var isClear: Bool { stop != .covered }
}

/// The square of pixels around the rim circle that the searches run over, with what they need of
/// each pixel worked out once.
///
/// A local index is `x + y * width` in the square, whose top-left pixel is source pixel (`originX`,
/// `originY`). The square is clipped to the image with one pixel to spare on each side, and the
/// pixels on its border are never walkable, so a walkable pixel's eight neighbours are always in it.
private struct Grid: Sendable {
    let mask: AlphaMask
    let field: DistanceField
    let centre: SIMD2<Double>
    let radius: Double
    let holeRadius: Double
    let rimRadius: Double
    let originX: Int
    let originY: Int
    let width: Int
    let height: Int
    /// Whether each pixel is a channel: in the image, with coverage below the threshold.
    let channel: [Bool]
    /// Whether the search may step into each pixel: a channel within the search's reach.
    let walkable: [Bool]
    /// What a step of length 1 into each walkable pixel costs.
    let weight: [Float]
    /// The pixels every search begins at.
    let sources: [Int32]

    init?(mask: AlphaMask, field: DistanceField, geometry: ArtGeometry) {
        let radius = geometry.radius
        let hole = geometry.holeRadius
        let rim = geometry.rimRadius
        guard
            radius > 0, radius.isFinite, hole > 0, hole.isFinite, rim > 0, rim.isFinite, rim > hole,
            geometry.centre.x.isFinite, geometry.centre.y.isFinite,
            mask.width > 0, mask.height > 0, mask.width == field.width, mask.height == field.height
        else {
            return nil
        }
        self.mask = mask
        self.field = field
        centre = SIMD2(Double(geometry.centre.x), Double(geometry.centre.y))
        self.radius = Double(radius)
        holeRadius = Double(hole)
        rimRadius = Double(rim)

        // The square around the reach, in Double until it is clipped, so a far-off centre or a huge
        // rim cannot overflow an Int.
        let reach = Double(rim) + Double(MazePaths.searchMargin)
        let half = reach.rounded(.up) + 2
        let left = max(centre.x.rounded(.down) - half, -1)
        let right = min(centre.x.rounded(.down) + half, Double(mask.width))
        let top = max(centre.y.rounded(.down) - half, -1)
        let bottom = min(centre.y.rounded(.down) + half, Double(mask.height))
        guard left < right, top < bottom else { return nil }
        originX = Int(left)
        originY = Int(top)
        width = Int(right) - originX + 1
        height = Int(bottom) - originY + 1

        let count = width * height
        var channel = [Bool](repeating: false, count: count)
        var walkable = [Bool](repeating: false, count: count)
        var weight = [Float](repeating: 0, count: count)
        var sources: [Int32] = []
        let reachSquared = reach * reach
        let sourceRadius = Double(MazePaths.sourceFraction) * Double(hole)
        let sourceSquared = sourceRadius * sourceRadius
        let centring = MazePaths.centring
        for y in 0 ..< height {
            let sourceY = originY + y
            guard sourceY >= 0, sourceY < mask.height else { continue }
            for x in 0 ..< width {
                let sourceX = originX + x
                guard sourceX >= 0, sourceX < mask.width else { continue }
                let index = sourceY * mask.width + sourceX
                guard mask.coverage[index] < SpokePoints.coverageThreshold else { continue }
                let local = y * width + x
                channel[local] = true
                let dx = Double(sourceX) + 0.5 - centre.x
                let dy = Double(sourceY) + 0.5 - centre.y
                let squared = dx * dx + dy * dy
                guard squared <= reachSquared else { continue }
                walkable[local] = true
                var clearance = field.distances[index]
                // Written so that a NaN takes the least clearance too.
                if !(clearance > MazePaths.leastClearance) { clearance = MazePaths.leastClearance }
                let ratio = centring / clearance
                weight[local] = 1 + ratio * ratio
                if squared <= sourceSquared {
                    sources.append(Int32(local))
                }
            }
        }
        guard !sources.isEmpty else { return nil }
        self.channel = channel
        self.walkable = walkable
        self.weight = weight
        self.sources = sources
    }

    // MARK: Searching

    /// Dijkstra's search from the sources over the 8-connected grid of walkable pixels.
    ///
    /// A diagonal step is taken only if both pixels it passes between are channels. With `near`, a
    /// step into a pixel marked in it costs `avoidanceFactor` times as much. With `target`, the
    /// search stops as soon as that pixel's cost is settled. Pixels come off the heap in the order
    /// of their cost and then their index, so the routes do not depend on how the heap breaks ties.
    func search(avoiding near: [Bool]?, until target: Int32?) -> Search {
        let count = width * height
        var cost = [Float](repeating: .infinity, count: count)
        var previous = [Int32](repeating: -1, count: count)
        var heap = Heap(capacity: max(count, 16))
        defer { heap.release() }
        for source in sources {
            cost[Int(source)] = 0
            heap.push(Heap.key(cost: 0, index: source))
        }

        let width = width
        let diagonal = Float(2).squareRoot()
        // (offset, x step, y step, length) for each of the eight neighbours, in a fixed order.
        let steps: [(Int, Int, Int, Float)] = [
            (1, 1, 0, 1), (-1, -1, 0, 1), (width, 0, 1, 1), (-width, 0, -1, 1),
            (width + 1, 1, 1, diagonal), (width - 1, -1, 1, diagonal),
            (-width + 1, 1, -1, diagonal), (-width - 1, -1, -1, diagonal),
        ]
        let avoids = near != nil
        let near = near ?? [false]
        let factor = MazePaths.avoidanceFactor
        let target = target.map(Int.init) ?? -1

        cost.withUnsafeMutableBufferPointer { cost in
            previous.withUnsafeMutableBufferPointer { previous in
                walkable.withUnsafeBufferPointer { walkable in
                    channel.withUnsafeBufferPointer { channel in
                        weight.withUnsafeBufferPointer { weight in
                            near.withUnsafeBufferPointer { near in
                                while let key = heap.pop() {
                                    let (reached, index) = Heap.split(key)
                                    let here = Int(index)
                                    if reached > cost[here] { continue }
                                    if here == target { break }
                                    for (offset, dx, dy, length) in steps {
                                        let next = here + offset
                                        guard walkable[next] else { continue }
                                        if dx != 0, dy != 0, !(channel[here + dx] && channel[here + dy * width]) {
                                            continue
                                        }
                                        var step = length * weight[next]
                                        if avoids, near[next] { step *= factor }
                                        let total = reached + step
                                        if total < cost[next] {
                                            cost[next] = total
                                            previous[next] = index
                                            heap.push(Heap.key(cost: total, index: Int32(next)))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return Search(cost: cost, previous: previous)
    }

    /// The pixels from where the search began to `end`, following the steps back.
    func trace(_ previous: [Int32], from end: Int32) -> [Int32] {
        var path = [end]
        var index = end
        while previous[Int(index)] >= 0 {
            index = previous[Int(index)]
            path.append(index)
        }
        return path.reversed()
    }

    /// The length of a path of pixels: 1 for a straight step, √2 for a diagonal one.
    func length(of path: [Int32]) -> Float {
        var total: Float = 0
        for k in path.indices.dropFirst() {
            let a = Int(path[k - 1])
            let b = Int(path[k])
            total += (a % width != b % width && a / width != b / width) ? Float(2).squareRoot() : 1
        }
        return total
    }

    // MARK: Openings

    /// The openings in the rim: the runs of channel pixels met walking round the rim circle, each a
    /// list of local indices in the order walked. The walk starts at angle 0, to the right of the
    /// centre, and turns towards +y in source pixels; a run across the start is joined into one.
    func openings() -> [[Int32]] {
        var runs: [[Int32]] = []
        var current: [Int32] = []
        var startsOpen = false
        for step in 0 ..< MazePaths.openingSteps {
            let angle = Double(step) / Double(MazePaths.openingSteps) * 2 * .pi
            let pixel = walkablePixel(at: centre + rimRadius * SIMD2(cos(angle), sin(angle)))
            if let pixel {
                if current.last != pixel { current.append(pixel) }
            } else if !current.isEmpty {
                runs.append(current)
                current = []
            }
            if step == 0 { startsOpen = pixel != nil }
        }
        if !current.isEmpty {
            if startsOpen, !runs.isEmpty {
                let head = runs[0].first == current.last ? Array(runs[0].dropFirst()) : runs[0]
                runs[0] = current + head
            } else {
                runs.append(current)
            }
        }
        return runs
    }

    /// The local index of the walkable pixel that source point `point` falls in, or nil.
    private func walkablePixel(at point: SIMD2<Double>) -> Int32? {
        let x = point.x.rounded(.down) - Double(originX)
        let y = point.y.rounded(.down) - Double(originY)
        guard x >= 0, x < Double(width), y >= 0, y < Double(height) else { return nil }
        let local = Int(y) * width + Int(x)
        return walkable[local] ? Int32(local) : nil
    }

    /// The pixel of `run` that the search reached with the greatest distance to the edge, the first
    /// in the run winning a tie; nil if the search reached none of it.
    func endPoint(of run: [Int32], costs: [Float]) -> Int32? {
        var best: Int32?
        var bestClearance = -Float.infinity
        for pixel in run where costs[Int(pixel)].isFinite {
            let clearance = field.distances[sourceIndex(of: pixel)]
            if best == nil || clearance > bestClearance {
                best = pixel
                bestClearance = clearance
            }
        }
        return best
    }

    // MARK: Second routes

    /// The second route to each first route's opening, where there is one worth keeping. The
    /// searches are independent, so they run at once; each writes only its own result.
    func secondRoutes(after firsts: [Found]) -> [Found] {
        var results = [Found?](repeating: nil, count: firsts.count)
        results.withUnsafeMutableBufferPointer { results in
            nonisolated(unsafe) let results = results
            DispatchQueue.concurrentPerform(iterations: firsts.count) { k in
                results[k] = secondRoute(after: firsts[k])
            }
        }
        return results.compactMap { $0 }
    }

    /// The route to `first`'s end point found by keeping away from `first`, if less than
    /// `mostShared` of it is near `first` and it is no longer than `longestDetour` times `first`.
    private func secondRoute(after first: Found) -> Found? {
        let reach = MazePaths.avoidanceReach
        var near = [Bool](repeating: false, count: width * height)
        for pixel in first.path {
            let x = Int(pixel) % width
            let y = Int(pixel) / width
            for nearY in max(y - reach, 0) ... min(y + reach, height - 1) {
                for nearX in max(x - reach, 0) ... min(x + reach, width - 1) {
                    near[nearY * width + nearX] = true
                }
            }
        }
        let search = search(avoiding: near, until: first.end)
        guard search.cost[Int(first.end)].isFinite else { return nil }
        let path = trace(search.previous, from: first.end)
        let shared = Float(path.count(where: { near[Int($0)] })) / Float(path.count)
        guard shared < MazePaths.mostShared, length(of: path) <= MazePaths.longestDetour * length(of: first.path)
        else {
            return nil
        }
        return Found(opening: first.opening, end: first.end, path: path, isAlternative: true, shared: shared)
    }

    // MARK: The exit leg

    /// The straight leg from end point `end` out of the eye, as source points 1 pixel apart after
    /// the end point's centre, the last at the leg's end.
    ///
    /// The leg runs radially, away from the centre, unless the clear run that way is shorter than the
    /// rim radius and meets the eye; then it takes the direction within `largestTurn` degrees of
    /// radial with the longest clear run. A run clear of the eye altogether, to the image's edge or
    /// the geometry's radius, beats any that meets it, and among those the smaller turn wins: a line
    /// turned further from radial would otherwise win only for running further across to the radius.
    /// Among runs that meet the eye the longer wins, and the smaller turn a tie.
    func exitLeg(from end: Int32) -> [SIMD2<Double>] {
        let start = pixelCentre(of: end)
        let radial = atan2(start.y - centre.y, start.x - centre.x)
        var bestAngle = radial
        var best = clearRun(from: start, angle: radial)
        if !best.isClear, best.length < rimRadius {
            for turn in 1 ... MazePaths.largestTurn {
                for sign in [1.0, -1.0] {
                    let angle = radial + sign * Double(turn) * .pi / 180
                    let run = clearRun(from: start, angle: angle)
                    let better = run.isClear ? !best.isClear : (!best.isClear && run.length > best.length)
                    if better {
                        bestAngle = angle
                        best = run
                    }
                }
            }
        }
        let length = best.stop == .radius ? best.length : max(best.length - Double(MazePaths.exitMargin), 0)
        let direction = SIMD2(cos(bestAngle), sin(bestAngle))
        var points: [SIMD2<Double>] = []
        var t = 1.0
        while t < length - 1e-3 {
            points.append(start + t * direction)
            t += 1
        }
        if length > 0 {
            points.append(start + length * direction)
        }
        return points
    }

    /// How far the line from source point `start` at `angle` runs before it meets a covered pixel,
    /// leaves the image or reaches the geometry's radius from the centre.
    ///
    /// The line is walked pixel by pixel through every pixel it passes through, so no covered pixel
    /// it clips is missed; the length is where it enters the first pixel that stops it.
    private func clearRun(from start: SIMD2<Double>, angle: Double) -> ClearRun {
        let direction = SIMD2(cos(angle), sin(angle))
        let offset = start - centre
        let along = (offset * direction).sum()
        let beyond = (offset * offset).sum() - radius * radius
        let toRadius = beyond >= 0 ? 0 : -along + (along * along - beyond).squareRoot()

        var x = Int(start.x.rounded(.down))
        var y = Int(start.y.rounded(.down))
        let stepX = direction.x > 0 ? 1 : -1
        let stepY = direction.y > 0 ? 1 : -1
        var nextX = direction.x == 0 ? .infinity : (Double(direction.x > 0 ? x + 1 : x) - start.x) / direction.x
        var nextY = direction.y == 0 ? .infinity : (Double(direction.y > 0 ? y + 1 : y) - start.y) / direction.y
        let deltaX = direction.x == 0 ? .infinity : 1 / abs(direction.x)
        let deltaY = direction.y == 0 ? .infinity : 1 / abs(direction.y)
        while true {
            let entry: Double
            if nextX <= nextY {
                x += stepX
                entry = nextX
                nextX += deltaX
            } else {
                y += stepY
                entry = nextY
                nextY += deltaY
            }
            if entry > toRadius { return ClearRun(length: toRadius, stop: .radius) }
            guard x >= 0, x < mask.width, y >= 0, y < mask.height else {
                return ClearRun(length: entry, stop: .edge)
            }
            if mask.coverage[y * mask.width + x] >= SpokePoints.coverageThreshold {
                return ClearRun(length: entry, stop: .covered)
            }
        }
    }

    // MARK: The finished route

    /// `found` with its exit leg, smoothed and resampled, in eye units; nil if no smoothing, not even
    /// none, keeps every point on a channel pixel, or the route has no length.
    ///
    /// The pixels nearer the centre than the hole's radius are dropped, so the route starts where it
    /// crosses it. The leg is joined on before smoothing, so the corner at the opening is rounded;
    /// the two ends stay where they are. If a smoothed route strays off the channels, the smoothing
    /// is halved and tried again, down to none. Unsmoothed, every point lies on the segment between
    /// two neighbouring channel pixels' centres, or on the clear exit leg, so it stays on a channel.
    func route(_ found: Found, leg: [SIMD2<Double>]) -> MazeRoute? {
        var start = 0
        for (k, pixel) in found.path.enumerated() {
            let offset = pixelCentre(of: pixel) - centre
            if (offset * offset).sum() < holeRadius * holeRadius { start = k + 1 }
        }
        guard start < found.path.count else { return nil }
        let maze = found.path[start...].map(pixelCentre(of:))
        let exitVertex = maze.count - 1
        let raw = maze + leg

        var halfWidth = MazePaths.smoothingHalfWidth
        while true {
            if let route = resample(Self.smooth(raw, halfWidth: halfWidth), exitVertex: exitVertex, found: found) {
                return route
            }
            if halfWidth == 0 { return nil }
            halfWidth /= 2
        }
    }

    /// The moving average of `points` over up to `halfWidth` on either side. The window shrinks
    /// evenly towards the ends, so it stays centred and the two ends stay where they are.
    private static func smooth(_ points: [SIMD2<Double>], halfWidth: Int) -> [SIMD2<Double>] {
        guard halfWidth > 0, points.count > 2 else { return points }
        var sums = [SIMD2<Double>](repeating: .zero, count: points.count + 1)
        for (k, point) in points.enumerated() {
            sums[k + 1] = sums[k] + point
        }
        let last = points.count - 1
        return points.indices.map { k in
            let reach = min(halfWidth, k, last - k)
            return (sums[k + reach + 1] - sums[k - reach]) / Double(2 * reach + 1)
        }
    }

    /// `points` resampled at the whole number of equal steps nearest `pointSpacing` apart along it,
    /// in eye units; nil if a point falls off the channels or the line has no length.
    private func resample(_ points: [SIMD2<Double>], exitVertex: Int, found: Found) -> MazeRoute? {
        var along = [Double](repeating: 0, count: points.count)
        for k in points.indices.dropFirst() {
            let segment = points[k] - points[k - 1]
            along[k] = along[k - 1] + (segment * segment).sum().squareRoot()
        }
        let total = along[points.count - 1]
        guard total > 0 else { return nil }
        let steps = max(1, Int((total / Double(MazePaths.pointSpacing)).rounded()))
        let spacing = total / Double(steps)

        let scale = Float(radius)
        let artCentre = SIMD2<Float>(Float(centre.x), Float(centre.y))
        var resampled: [SIMD2<Float>] = []
        resampled.reserveCapacity(steps + 1)
        var segment = 1
        for k in 0 ... steps {
            let distance = k == steps ? total : Double(k) * spacing
            while segment < points.count - 1, along[segment] < distance { segment += 1 }
            let from = points[segment - 1]
            let to = points[segment]
            let span = along[segment] - along[segment - 1]
            let fraction = span > 0 ? min(max((distance - along[segment - 1]) / span, 0), 1) : 1
            let source = from + (to - from) * fraction
            let point = SIMD2<Float>(Float((source.x - centre.x) / radius), Float(-(source.y - centre.y) / radius))
            // Checked where the renderer will put it: back from eye units to source pixels.
            guard isChannel(artCentre + SIMD2(point.x, -point.y) * scale) else { return nil }
            resampled.append(point)
        }
        let exitIndex = min(max(Int((along[exitVertex] / spacing - 1e-9).rounded(.up)), 0), steps)
        return MazeRoute(
            points: resampled,
            spacing: Float(spacing / radius),
            exitIndex: exitIndex,
            opening: found.opening,
            isAlternative: found.isAlternative
        )
    }

    // MARK: Pixels

    /// Whether source point `point` falls in a channel pixel of the image.
    private func isChannel(_ point: SIMD2<Float>) -> Bool {
        let x = point.x.rounded(.down)
        let y = point.y.rounded(.down)
        guard x >= 0, x < Float(mask.width), y >= 0, y < Float(mask.height) else { return false }
        return mask.coverage[Int(y) * mask.width + Int(x)] < SpokePoints.coverageThreshold
    }

    /// The centre of the pixel at local index `local`, in source pixels.
    private func pixelCentre(of local: Int32) -> SIMD2<Double> {
        SIMD2(
            Double(originX + Int(local) % width) + 0.5,
            Double(originY + Int(local) / width) + 0.5
        )
    }

    /// The index in the mask and the field of the pixel at local index `local`, which is in the image.
    private func sourceIndex(of local: Int32) -> Int {
        (originY + Int(local) / width) * mask.width + originX + Int(local) % width
    }
}

/// A binary min-heap of search keys, each a cost and a local index packed into one integer.
///
/// A cost is never negative, so its bit pattern orders as the cost does, and the packed keys order
/// by cost and then by index. Its storage is managed by hand, to keep the search quick even in a
/// debug build; `release` frees it.
private struct Heap {
    private var storage: UnsafeMutablePointer<UInt64>
    private var capacity: Int
    private var count = 0

    init(capacity: Int) {
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
    }

    static func key(cost: Float, index: Int32) -> UInt64 {
        UInt64(cost.bitPattern) << 32 | UInt64(UInt32(bitPattern: index))
    }

    static func split(_ key: UInt64) -> (cost: Float, index: Int32) {
        (Float(bitPattern: UInt32(truncatingIfNeeded: key >> 32)), Int32(bitPattern: UInt32(truncatingIfNeeded: key)))
    }

    mutating func push(_ key: UInt64) {
        if count == capacity {
            let grown = UnsafeMutablePointer<UInt64>.allocate(capacity: capacity * 2)
            grown.moveInitialize(from: storage, count: count)
            storage.deallocate()
            storage = grown
            capacity *= 2
        }
        var child = count
        count += 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard storage[parent] > key else { break }
            storage[child] = storage[parent]
            child = parent
        }
        storage[child] = key
    }

    mutating func pop() -> UInt64? {
        guard count > 0 else { return nil }
        let top = storage[0]
        count -= 1
        guard count > 0 else { return top }
        let last = storage[count]
        var parent = 0
        while true {
            var child = 2 * parent + 1
            guard child < count else { break }
            if child + 1 < count, storage[child + 1] < storage[child] { child += 1 }
            guard storage[child] < last else { break }
            storage[parent] = storage[child]
            parent = child
        }
        storage[parent] = last
        return top
    }

    func release() {
        storage.deallocate()
    }
}
