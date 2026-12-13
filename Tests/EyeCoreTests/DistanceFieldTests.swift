import Dispatch
import EyeCore
import Foundation
import Testing

// MARK: Making test masks

/// A coverage from 0 to 1 as the nearest 8-bit alpha, as an anti-aliased image would store it.
private func alpha(_ coverage: Double) -> UInt8 {
    UInt8((min(max(coverage, 0), 1) * 255).rounded())
}

/// How much of the interval [i, i + 1) lies inside (lower, upper).
private func overlap(_ i: Int, _ lower: Double, _ upper: Double) -> Double {
    max(0, min(Double(i + 1), upper) - max(Double(i), lower))
}

/// A mask whose coverage is given exactly, for axis-aligned shapes.
private func analyticMask(width: Int, height: Int, coverage: (Int, Int) -> Double) -> AlphaMask {
    var values = [UInt8](repeating: 0, count: width * height)
    for y in 0 ..< height {
        for x in 0 ..< width {
            values[y * width + x] = alpha(coverage(x, y))
        }
    }
    return AlphaMask(width: width, height: height, coverage: values)
}

/// A mask whose coverage is the fraction of 16 x 16 sample points in each pixel that `inside`
/// accepts, for curved and slanted shapes.
private func supersampledMask(
    width: Int,
    height: Int,
    inside: @escaping @Sendable (Double, Double) -> Bool
) -> AlphaMask {
    let samples = 16
    var values = [UInt8](repeating: 0, count: width * height)
    values.withUnsafeMutableBufferPointer { values in
        nonisolated(unsafe) let values = values
        DispatchQueue.concurrentPerform(iterations: height) { y in
            for x in 0 ..< width {
                var count = 0
                for j in 0 ..< samples {
                    for i in 0 ..< samples {
                        let sx = Double(x) + (Double(i) + 0.5) / Double(samples)
                        let sy = Double(y) + (Double(j) + 0.5) / Double(samples)
                        if inside(sx, sy) { count += 1 }
                    }
                }
                values[y * width + x] = alpha(Double(count) / Double(samples * samples))
            }
        }
    }
    return AlphaMask(width: width, height: height, coverage: values)
}

// MARK: Measuring errors

private struct Errors {
    /// The largest error over the pixels checked.
    var max: Double
    /// The root mean square error over the pixels checked whose true distance is within 2 px of the edge.
    var rmsNearEdge: Double
}

/// Compares `field` with `truth`, the exact signed distance at a point, at every pixel centre at
/// least `margin` pixels from the image's borders.
private func errors(of field: DistanceField, margin: Int = 0, truth: (Double, Double) -> Double) -> Errors {
    var largest = 0.0
    var squares = 0.0
    var near = 0
    for y in margin ..< field.height - margin {
        for x in margin ..< field.width - margin {
            let expected = truth(Double(x) + 0.5, Double(y) + 0.5)
            let error = Double(field[x: x, y: y]) - expected
            largest = max(largest, abs(error))
            if abs(expected) <= 2 {
                squares += error * error
                near += 1
            }
        }
    }
    return Errors(max: largest, rmsNearEdge: near > 0 ? (squares / Double(near)).squareRoot() : 0)
}

private func boxDistance(_ x: Double, _ y: Double, halfWidth: Double, halfHeight: Double) -> Double {
    let qx = abs(x - 128) - halfWidth
    let qy = abs(y - 128) - halfHeight
    let outside = (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot()
    return outside + min(max(qx, qy), 0)
}

// MARK: Straight edges

@Test(arguments: [100.0, 100.5, 100.3, 37.75])
func verticalEdgeIsExact(edge: Double) {
    // Inside where x < edge.
    let mask = analyticMask(width: 211, height: 67) { x, _ in overlap(x, -.infinity, edge) }
    let field = DistanceField(mask: mask)
    #expect(field.width == 211 && field.height == 67)
    #expect(errors(of: field) { x, _ in x - edge }.max <= 0.01)
}

@Test(arguments: [100.0, 100.5, 100.3, 37.75])
func horizontalEdgeIsExact(edge: Double) {
    // Inside where y < edge.
    let mask = analyticMask(width: 67, height: 211) { _, y in overlap(y, -.infinity, edge) }
    let field = DistanceField(mask: mask)
    #expect(field.width == 67 && field.height == 211)
    #expect(errors(of: field) { _, y in y - edge }.max <= 0.01)
}

@Test func hardEdgeIsHalfAPixelFromTheNearestCentres() {
    // Inside where x < 40, with no anti-aliasing.
    let vertical = DistanceField(mask: analyticMask(width: 97, height: 23) { x, _ in x < 40 ? 1 : 0 })
    for y in [0, 11, 22] {
        #expect(abs(vertical[x: 38, y: y] - -1.5) <= 1e-5)
        #expect(abs(vertical[x: 39, y: y] - -0.5) <= 1e-5)
        #expect(abs(vertical[x: 40, y: y] - 0.5) <= 1e-5)
        #expect(abs(vertical[x: 41, y: y] - 1.5) <= 1e-5)
    }
    // Inside where y >= 12.
    let horizontal = DistanceField(mask: analyticMask(width: 23, height: 31) { _, y in y >= 12 ? 1 : 0 })
    for x in [0, 7, 22] {
        #expect(abs(horizontal[x: x, y: 10] - 1.5) <= 1e-5)
        #expect(abs(horizontal[x: x, y: 11] - 0.5) <= 1e-5)
        #expect(abs(horizontal[x: x, y: 12] - -0.5) <= 1e-5)
        #expect(abs(horizontal[x: x, y: 13] - -1.5) <= 1e-5)
    }
}

// MARK: Curved and slanted edges

struct Disc: Sendable, CustomStringConvertible {
    var x: Double
    var y: Double
    var radius: Double

    var description: String { "centre (\(x), \(y)) radius \(radius)" }
}

@Test(arguments: [
    Disc(x: 128, y: 128, radius: 60),
    Disc(x: 130.3, y: 125.7, radius: 40.5),
    Disc(x: 100.5, y: 140.25, radius: 7.3),
    Disc(x: 128, y: 128, radius: 100),
])
func discIsAccurate(disc: Disc) {
    func distance(_ x: Double, _ y: Double) -> Double {
        ((x - disc.x) * (x - disc.x) + (y - disc.y) * (y - disc.y)).squareRoot() - disc.radius
    }
    let mask = supersampledMask(width: 256, height: 256) { x, y in
        (x - disc.x) * (x - disc.x) + (y - disc.y) * (y - disc.y) < disc.radius * disc.radius
    }
    let measured = errors(of: DistanceField(mask: mask), truth: distance)
    #expect(measured.max <= 0.3)
    #expect(measured.rmsNearEdge <= 0.08)
}

@Test func ringIsAccurateAndSigned() {
    let inner = 30.4
    let outer = 60.2
    @Sendable func radius(_ x: Double, _ y: Double) -> Double {
        ((x - 128) * (x - 128) + (y - 128) * (y - 128)).squareRoot()
    }
    let mask = supersampledMask(width: 256, height: 256) { x, y in
        radius(x, y) > inner && radius(x, y) < outer
    }
    let field = DistanceField(mask: mask)
    let measured = errors(of: field) { x, y in max(inner - radius(x, y), radius(x, y) - outer) }
    #expect(measured.max <= 0.3)
    #expect(measured.rmsNearEdge <= 0.08)

    #expect(field[x: 128, y: 128] > 0)  // the hole
    #expect(field[x: 128 + 45, y: 128] < 0)  // the band
    #expect(field[x: 128, y: 128 - 45] < 0)
    #expect(field[x: 5, y: 5] > 0)  // outside
    #expect(field[x: 250, y: 128] > 0)
}

@Test(arguments: [10.0, 30.0, 45.0, 63.4])
func slantedEdgeIsAccurate(degrees: Double) {
    let angle = degrees * Double.pi / 180
    let normalX = cos(angle)
    let normalY = sin(angle)
    @Sendable func distance(_ x: Double, _ y: Double) -> Double {
        (x - 128.2) * normalX + (y - 127.9) * normalY
    }
    let mask = supersampledMask(width: 256, height: 256) { x, y in distance(x, y) < 0 }
    // Away from the borders, where the image cuts the half-plane off.
    #expect(errors(of: DistanceField(mask: mask), margin: 64, truth: distance).max <= 0.2)
}

@Test(arguments: [(40.25, 25.5), (40.0, 25.0)])
func boxIsAccurate(halfWidth: Double, halfHeight: Double) {
    let mask = analyticMask(width: 256, height: 256) { x, y in
        overlap(x, 128 - halfWidth, 128 + halfWidth) * overlap(y, 128 - halfHeight, 128 + halfHeight)
    }
    let measured = errors(of: DistanceField(mask: mask)) { x, y in
        boxDistance(x, y, halfWidth: halfWidth, halfHeight: halfHeight)
    }
    // The error is largest at the corners.
    #expect(measured.max <= 0.4)
}

// MARK: Edge cases

@Test func emptyMaskIsInfinitelyFarOutside() {
    let field = DistanceField(mask: AlphaMask(width: 7, height: 5, coverage: [UInt8](repeating: 0, count: 35)))
    #expect(field.distances.count == 35)
    #expect(field.distances.allSatisfy { $0 == .infinity })
}

@Test func fullMaskIsInfinitelyFarInside() {
    let field = DistanceField(mask: AlphaMask(width: 7, height: 5, coverage: [UInt8](repeating: 255, count: 35)))
    #expect(field.distances.count == 35)
    #expect(field.distances.allSatisfy { $0 == -.infinity })
}

@Test func singlePixelMasks() {
    #expect(DistanceField(mask: AlphaMask(width: 1, height: 1, coverage: [0]))[x: 0, y: 0] == .infinity)
    #expect(DistanceField(mask: AlphaMask(width: 1, height: 1, coverage: [255]))[x: 0, y: 0] == -.infinity)
    // Both a shape pixel and an empty pixel: the edge is where coverage crosses one half.
    let half = DistanceField(mask: AlphaMask(width: 1, height: 1, coverage: [51]))
    #expect(abs(half[x: 0, y: 0] - 0.3) <= 1e-5)
}

@Test func singleRowAndSingleColumnMasks() {
    let coverage: [UInt8] = [255, 255, 255, 0, 0, 0, 0, 0, 0]
    let expected: [Float] = [-2.5, -1.5, -0.5, 0.5, 1.5, 2.5, 3.5, 4.5, 5.5]

    let row = DistanceField(mask: AlphaMask(width: 9, height: 1, coverage: coverage))
    let column = DistanceField(mask: AlphaMask(width: 1, height: 9, coverage: coverage))
    for i in 0 ..< 9 {
        #expect(abs(row[x: i, y: 0] - expected[i]) <= 1e-5)
        #expect(abs(column[x: 0, y: i] - expected[i]) <= 1e-5)
    }
}
