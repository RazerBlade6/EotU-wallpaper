import EyeCore
import Testing

/// A mask of `width` x `height` pixels, each pixel's coverage given by `coverage`.
private func mask(width: Int, height: Int, coverage: (Int, Int) -> UInt8) -> AlphaMask {
    var values = [UInt8](repeating: 0, count: width * height)
    for y in 0 ..< height {
        for x in 0 ..< width {
            values[y * width + x] = coverage(x, y)
        }
    }
    return AlphaMask(width: width, height: height, coverage: values)
}

/// The source pixel whose centre `point`, in eye units, stands for under `geometry`.
private func sourcePixel(of point: SIMD2<Float>, geometry: ArtGeometry) -> (x: Int, y: Int) {
    let source = geometry.centre + SIMD2(point.x, -point.y) * geometry.radius
    return (Int(source.x.rounded(.down)), Int(source.y.rounded(.down)))
}

// A 100 x 80 field, its centre at (50, 40), a radius of 40 and a rim of 20 source pixels.
private let geometry = ArtGeometry(
    width: 100, height: 80, centre: SIMD2(50, 40), radius: 40, holeRadius: 5, rimRadius: 20
)

@Test func onlyCoveredPixelsBeyondTheRimArePoints() {
    // A disc inside the rim, fully covered, which gives no points; a bar beyond it to the right, half
    // of it at the threshold and half just under it; and a speck beyond it to the left.
    let art = mask(width: 100, height: 80) { x, y in
        let dx = Double(x) + 0.5 - 50
        let dy = Double(y) + 0.5 - 40
        if dx * dx + dy * dy <= 15 * 15 { return 255 }
        if (75 ..< 85).contains(x), (38 ..< 42).contains(y) { return y < 40 ? 128 : 127 }
        if x == 10, y == 40 { return 200 }
        return 0
    }
    let points = SpokePoints.points(in: art, geometry: geometry)
    #expect(points.count == 21)
    for point in points {
        let (x, y) = sourcePixel(of: point, geometry: geometry)
        #expect(art.coverage[y * 100 + x] >= SpokePoints.coverageThreshold, "(\(x), \(y))")
        let offset = SIMD2(Float(x) + 0.5, Float(y) + 0.5) - geometry.centre
        #expect((offset * offset).sum() > geometry.rimRadius * geometry.rimRadius, "(\(x), \(y))")
    }
    // In row order: the bar's two rows of ten, then the speck, whose row comes after them.
    #expect(sourcePixel(of: points[0], geometry: geometry) == (75, 38))
    #expect(sourcePixel(of: points[19], geometry: geometry) == (84, 39))
    #expect(sourcePixel(of: points[20], geometry: geometry) == (10, 40))
}

@Test func aPointIsItsPixelsCentreInEyeUnits() {
    let art = mask(width: 100, height: 80) { x, y in x == 80 && y == 10 ? 255 : 0 }
    let points = SpokePoints.points(in: art, geometry: geometry)
    // The centre of pixel (80, 10) is 30.5 right of and 29.5 above (50, 40), over a radius of 40.
    #expect(points == [SIMD2(30.5 / 40, 29.5 / 40)])

    // Times the eye scale, it is the scene position the renderer maps back to that pixel's centre:
    // source = centre + (p.x, -p.y) / (eyeScale / radius).
    let eyeScale: Float = 0.9
    let p = points[0] * eyeScale
    let source = geometry.centre + SIMD2(p.x, -p.y) / (eyeScale / geometry.radius)
    #expect(abs(source.x - 80.5) <= 1e-4 && abs(source.y - 10.5) <= 1e-4, "\(source)")
}

@Test func thePointsAreThinnedEvenlyToTheLimit() {
    // Every pixel beyond the rim is covered: far more candidates than the limit.
    let art = mask(width: 100, height: 80) { _, _ in 255 }
    var candidates = 0
    for y in 0 ..< 80 {
        for x in 0 ..< 100 {
            let offset = SIMD2(Float(x) + 0.5, Float(y) + 0.5) - geometry.centre
            if (offset * offset).sum() > 400 { candidates += 1 }
        }
    }
    #expect(candidates > 2 * SpokePoints.limit)

    let points = SpokePoints.points(in: art, geometry: geometry)
    #expect(SpokePoints.limit == 2048)
    #expect(points.count == SpokePoints.limit)
    #expect(Set(points.map { [$0.x, $0.y] }).count == points.count)
    #expect(SpokePoints.points(in: art, geometry: geometry) == points)
    // The first candidate is kept, and the points are spread over every row, top to bottom.
    #expect(sourcePixel(of: points[0], geometry: geometry) == (0, 0))
    #expect(sourcePixel(of: points[points.count - 1], geometry: geometry).y == 79)
    var rows = Set<Int>()
    for point in points {
        rows.insert(sourcePixel(of: point, geometry: geometry).y)
    }
    #expect(rows.count == 80)

    // Exactly the limit is kept as it is.
    var exact = 0
    let limited = mask(width: 100, height: 80) { x, y in
        let offset = SIMD2(Float(x) + 0.5, Float(y) + 0.5) - geometry.centre
        guard (offset * offset).sum() > 400, exact < SpokePoints.limit else { return 0 }
        exact += 1
        return 255
    }
    #expect(SpokePoints.points(in: limited, geometry: geometry).count == SpokePoints.limit)
}

@Test func withoutCoverageBeyondTheRimOrARadiusThereAreNoPoints() {
    let inside = mask(width: 100, height: 80) { x, y in (45 ..< 55).contains(x) && (35 ..< 45).contains(y) ? 255 : 0 }
    #expect(SpokePoints.points(in: inside, geometry: geometry).isEmpty)
    let full = mask(width: 100, height: 80) { _, _ in 255 }
    var flat = geometry
    flat.radius = 0
    #expect(SpokePoints.points(in: full, geometry: flat).isEmpty)
}
