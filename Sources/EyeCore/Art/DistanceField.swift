import Dispatch

/// The signed distance from each pixel of a mask to the edge of its shape.
///
/// A value is the distance in pixels from the pixel's centre to the edge: positive outside the
/// shape, negative inside. The edge is where coverage is one half, so the anti-aliasing of the
/// source places it to a fraction of a pixel. `distances` is row by row with the top row first,
/// like the mask it is made from.
///
/// A mask with no covered pixel at all gives positive infinity everywhere, and one with no
/// uncovered pixel gives negative infinity everywhere: there is no edge to measure to.
public struct DistanceField: Sendable {
    public let width: Int
    public let height: Int
    public let distances: [Float]

    /// The half-width of the window searched around the nearest pixel: 2 makes it 5 x 5.
    private static let windowRadius = 2

    public subscript(x x: Int, y y: Int) -> Float {
        precondition(x >= 0 && x < width && y >= 0 && y < height, "pixel out of range")
        return distances[y * width + x]
    }

    /// Computes the field. Synchronous, and safe to call from any thread; the work is spread over
    /// the cores with `concurrentPerform`.
    ///
    /// With coverage `a` from 0 to 1, shape pixels are those with `a > 0` and empty pixels those
    /// with `a < 1`; a partly covered pixel is both. Exact nearest-pixel transforms find, for every
    /// pixel, the nearest shape pixel and the nearest empty pixel. The nearest pixel alone is only
    /// good to about a pixel, so the value is then refined over the 5 x 5 window around it: outside
    /// (`a < 0.5`) it is the least `|p - q| + (0.5 - a_q)` over shape pixels `q` in the window, and
    /// inside it is minus the least `|p - q| + (a_q - 0.5)` over empty pixels `q`. The coverage term
    /// moves the edge from the pixel's centre to where coverage crosses one half.
    public init(mask: AlphaMask) {
        let width = mask.width
        let height = mask.height
        let count = width * height
        precondition(count <= Int(Int32.max), "the mask is too large to index with 32-bit integers")
        self.width = width
        self.height = height

        let coverage = mask.coverage
        let hasShape = coverage.contains { $0 > 0 }
        let hasEmpty = coverage.contains { $0 < 255 }
        guard hasShape else {
            distances = [Float](repeating: .infinity, count: count)
            return
        }
        guard hasEmpty else {
            distances = [Float](repeating: -.infinity, count: count)
            return
        }

        let nearestShape = Self.nearestPixels(seeds: coverage.map { $0 > 0 }, width: width, height: height)
        let nearestEmpty = Self.nearestPixels(seeds: coverage.map { $0 < 255 }, width: width, height: height)

        var distances = [Float](repeating: 0, count: count)
        coverage.withUnsafeBufferPointer { coverage in
            nearestShape.withUnsafeBufferPointer { nearestShape in
                nearestEmpty.withUnsafeBufferPointer { nearestEmpty in
                    distances.withUnsafeMutableBufferPointer { distances in
                        // Each row writes only its own values, so the rows can run at once.
                        nonisolated(unsafe) let coverage = coverage
                        nonisolated(unsafe) let nearestShape = nearestShape
                        nonisolated(unsafe) let nearestEmpty = nearestEmpty
                        nonisolated(unsafe) let distances = distances
                        DispatchQueue.concurrentPerform(iterations: height) { y in
                            for x in 0 ..< width {
                                let index = y * width + x
                                // a < 0.5: 127 / 255 is just under one half, 128 / 255 just over.
                                let outside = coverage[index] < 128
                                let nearest = Int(outside ? nearestShape[index] : nearestEmpty[index])
                                let distance = Self.refine(
                                    x: x,
                                    y: y,
                                    around: nearest,
                                    outside: outside,
                                    coverage: coverage,
                                    width: width,
                                    height: height
                                )
                                distances[index] = outside ? distance : -distance
                            }
                        }
                    }
                }
            }
        }
        self.distances = distances
    }

    /// The least distance to the edge through the qualifying pixels in the window around `nearest`.
    private static func refine(
        x: Int,
        y: Int,
        around nearest: Int,
        outside: Bool,
        coverage: UnsafeBufferPointer<UInt8>,
        width: Int,
        height: Int
    ) -> Float {
        let nearestX = nearest % width
        let nearestY = nearest / width
        var best = Float.infinity
        for qy in max(0, nearestY - windowRadius) ... min(height - 1, nearestY + windowRadius) {
            for qx in max(0, nearestX - windowRadius) ... min(width - 1, nearestX + windowRadius) {
                let alpha = coverage[qy * width + qx]
                // Outside, measure to shape pixels; inside, to empty pixels.
                if outside ? alpha == 0 : alpha == 255 { continue }
                let a = Float(alpha) / 255
                let dx = Float(qx - x)
                let dy = Float(qy - y)
                let distance = (dx * dx + dy * dy).squareRoot() + (outside ? 0.5 - a : a - 0.5)
                best = min(best, distance)
            }
        }
        return best
    }

    /// For every pixel, the index of the nearest seed pixel, by the Euclidean distance between pixel
    /// centres. There must be at least one seed.
    ///
    /// The exact transform of Felzenszwalb and Huttenlocher, tracking which pixel is nearest rather
    /// than only how far it is: a pass down each column finds the nearest seed in that column, then
    /// a pass along each row takes the lower envelope of the parabolas those leave.
    private static func nearestPixels(seeds: [Bool], width: Int, height: Int) -> [Int32] {
        let count = width * height
        // The row of the nearest seed in the same column, or -1 if the column has none.
        var columnNearest = [Int32](repeating: -1, count: count)
        var nearest = [Int32](repeating: 0, count: count)

        seeds.withUnsafeBufferPointer { seeds in
            columnNearest.withUnsafeMutableBufferPointer { columnNearest in
                nearest.withUnsafeMutableBufferPointer { nearest in
                    // Each column, then each row, writes only its own values, so they can run at once.
                    nonisolated(unsafe) let seeds = seeds
                    nonisolated(unsafe) let columnNearest = columnNearest
                    nonisolated(unsafe) let nearest = nearest

                    DispatchQueue.concurrentPerform(iterations: width) { x in
                        columnPass(x: x, seeds: seeds, columnNearest: columnNearest, width: width, height: height)
                    }
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        rowPass(y: y, columnNearest: UnsafeBufferPointer(columnNearest), nearest: nearest, width: width)
                    }
                }
            }
        }
        return nearest
    }

    /// Down and then up column `x`, keeping the nearer of the last seed above and below each pixel.
    private static func columnPass(
        x: Int,
        seeds: UnsafeBufferPointer<Bool>,
        columnNearest: UnsafeMutableBufferPointer<Int32>,
        width: Int,
        height: Int
    ) {
        var last = -1
        for y in 0 ..< height {
            let index = y * width + x
            if seeds[index] { last = y }
            columnNearest[index] = Int32(last)
        }
        last = -1
        for y in stride(from: height - 1, through: 0, by: -1) {
            let index = y * width + x
            if seeds[index] { last = y }
            guard last >= 0 else { continue }
            let above = Int(columnNearest[index])
            if above < 0 || last - y < y - above {
                columnNearest[index] = Int32(last)
            }
        }
    }

    /// The lower envelope along row `y`: each column with a seed contributes the parabola
    /// `(q - x)² + f(q)`, where `f(q)` is the squared distance to that column's nearest seed, and
    /// every pixel takes the seed of the parabola lowest at its column.
    private static func rowPass(
        y: Int,
        columnNearest: UnsafeBufferPointer<Int32>,
        nearest: UnsafeMutableBufferPointer<Int32>,
        width: Int
    ) {
        let row = y * width
        func f(_ q: Int) -> Int {
            let dy = Int(columnNearest[row + q]) - y
            return dy * dy
        }
        withUnsafeTemporaryAllocation(of: Int.self, capacity: width) { vertices in
            withUnsafeTemporaryAllocation(of: Double.self, capacity: width + 1) { bounds in
                // vertices[0 ... k] are the columns whose parabolas make up the envelope, and parabola
                // k is lowest from bounds[k] to bounds[k + 1]. Integer heights keep it exact.
                var k = -1
                for q in 0 ..< width where columnNearest[row + q] >= 0 {
                    let lift = f(q) + q * q
                    if k < 0 {
                        k = 0
                        vertices[0] = q
                        bounds[0] = -.infinity
                        bounds[1] = .infinity
                        continue
                    }
                    var s: Double
                    while true {
                        let r = vertices[k]
                        s = Double(lift - (f(r) + r * r)) / Double(2 * (q - r))
                        if s <= bounds[k] && k > 0 {
                            k -= 1
                        } else {
                            break
                        }
                    }
                    k += 1
                    vertices[k] = q
                    bounds[k] = s
                    bounds[k + 1] = .infinity
                }
                // Every row has a seed column, because the whole mask has a seed.
                k = 0
                for q in 0 ..< width {
                    while bounds[k + 1] < Double(q) { k += 1 }
                    let r = vertices[k]
                    nearest[row + q] = columnNearest[row + r] * Int32(width) + Int32(r)
                }
            }
        }
    }
}
