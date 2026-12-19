import EyeCore
import Foundation
import Testing

/// Two routes with awkward values: a negative zero, a subnormal, the largest float and a point at
/// the exit index's last place, so the round trip has to be bit for bit.
private let routes = [
    MazeRoute(
        points: [SIMD2(0.0742, -0.0), SIMD2(0.1, 0.25), SIMD2(.leastNonzeroMagnitude, -.greatestFiniteMagnitude)],
        spacing: 0.00215,
        exitIndex: 2,
        opening: 0,
        isAlternative: false
    ),
    MazeRoute(
        points: [SIMD2(-0.5, 0.125), SIMD2(-0.75, 1.0 / 3)],
        spacing: 1.0 / 3,
        exitIndex: 0,
        opening: 27,
        isAlternative: true
    ),
]

/// `data` with the little-endian 32-bit value at `offset` replaced by `value`.
private func replacing(_ data: Data, at offset: Int, with value: UInt32) -> Data {
    var bytes = [UInt8](data)
    for k in 0 ..< 4 {
        bytes[offset + k] = UInt8(truncatingIfNeeded: value >> (8 * k))
    }
    return Data(bytes)
}

/// The offsets of the first route's fields in an encoded file.
private enum First {
    static let opening = 12
    static let flag = 16
    static let exitIndex = 17
    static let spacing = 21
    static let pointCount = 25
    static let points = 29
}

private func expectThrows(
    _ expected: MazeRouteFileError,
    _ data: Data,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(throws: expected, sourceLocation: sourceLocation) { try MazeRouteFile.decode(data) }
}

@Test func routesSurviveTheRoundTripExactly() throws {
    let data = MazeRouteFile.encode(routes)
    let decoded = try MazeRouteFile.decode(data)
    #expect(decoded == routes)
    // Bit for bit, which == alone would not show for a zero's sign.
    #expect(decoded[0].points[0].y.sign == .minus)
    #expect(MazeRouteFile.encode(decoded) == data)
    // No routes is a file too.
    #expect(try MazeRouteFile.decode(MazeRouteFile.encode([])) == [])
}

@Test func theFileHasTheAgreedLayout() {
    let data = MazeRouteFile.encode(routes)
    // The header, then each route's 17 bytes before its points, 8 bytes a point.
    #expect(data.count == 12 + (17 + 3 * 8) + (17 + 2 * 8))
    #expect(Array(data.prefix(4)) == Array("EYMR".utf8))
    #expect(Array(data[4 ..< 12]) == [1, 0, 0, 0, 2, 0, 0, 0])
    #expect(Array(data[First.opening ..< First.exitIndex]) == [0, 0, 0, 0, 0])
    #expect(Array(data[First.exitIndex ..< First.spacing]) == [2, 0, 0, 0])
    let spacing = Float(0.00215).bitPattern
    #expect(Array(data[First.spacing ..< First.pointCount]) == (0 ..< 4).map { UInt8(truncatingIfNeeded: spacing >> (8 * $0)) })
    #expect(Array(data[First.pointCount ..< First.points]) == [3, 0, 0, 0])
    // The second route's opening, 27, and its flag.
    let second = First.points + 3 * 8
    #expect(Array(data[second ..< second + 5]) == [27, 0, 0, 0, 1])
}

@Test func aFileThatIsNotOneIsRefused() {
    let data = MazeRouteFile.encode(routes)
    var wrongMagic = [UInt8](data)
    wrongMagic[0] = UInt8(ascii: "X")
    expectThrows(.wrongMagic, Data(wrongMagic))
    expectThrows(.truncated, Data())
    expectThrows(.truncated, Data("EYM".utf8))
    expectThrows(.unknownVersion(2), replacing(data, at: 4, with: 2))
}

@Test func aFileOfTheWrongLengthIsRefused() {
    let data = MazeRouteFile.encode(routes)
    // Cut short anywhere after the header, it ends too soon.
    for length in [13, First.points, First.points + 5, data.count - 1] {
        expectThrows(.truncated, data.prefix(length))
    }
    expectThrows(.overLong(extraBytes: 3), data + Data([0, 0, 0]))
}

@Test func absurdCountsAreRefused() {
    let data = MazeRouteFile.encode(routes)
    expectThrows(.badRouteCount(-1), replacing(data, at: 8, with: UInt32(bitPattern: -1)))
    expectThrows(.badRouteCount(MazeRouteFile.mostRoutes + 1), replacing(data, at: 8, with: UInt32(MazeRouteFile.mostRoutes + 1)))
    // Within the limit but more than the file holds: it ends too soon.
    expectThrows(.truncated, replacing(data, at: 8, with: 3))
    expectThrows(.badPointCount(route: 0, count: -2), replacing(data, at: First.pointCount, with: UInt32(bitPattern: -2)))
    expectThrows(
        .badPointCount(route: 0, count: MazeRouteFile.mostPoints + 1),
        replacing(data, at: First.pointCount, with: UInt32(MazeRouteFile.mostPoints + 1))
    )
    expectThrows(.truncated, replacing(data, at: First.pointCount, with: 1_000))
}

@Test func badRouteValuesAreRefused() {
    let data = MazeRouteFile.encode(routes)
    expectThrows(.badOpening(route: 0, opening: -1), replacing(data, at: First.opening, with: UInt32(bitPattern: -1)))
    var flag = [UInt8](data)
    flag[First.flag] = 2
    expectThrows(.badFlag(route: 0, value: 2), Data(flag))
    expectThrows(
        .exitOutsidePoints(route: 0, exitIndex: 3, pointCount: 3),
        replacing(data, at: First.exitIndex, with: 3)
    )
    expectThrows(
        .exitOutsidePoints(route: 0, exitIndex: -1, pointCount: 3),
        replacing(data, at: First.exitIndex, with: UInt32(bitPattern: -1))
    )
    expectThrows(.notFinite(route: 0), replacing(data, at: First.spacing, with: Float.nan.bitPattern))
    expectThrows(.notFinite(route: 0), replacing(data, at: First.points + 12, with: Float.infinity.bitPattern))
    // In the second route too, and the error says which.
    expectThrows(.notFinite(route: 1), replacing(data, at: data.count - 4, with: (-Float.infinity).bitPattern))
}

@Test func everyErrorDescribesItself() {
    let errors: [MazeRouteFileError] = [
        .wrongMagic, .unknownVersion(2), .truncated, .overLong(extraBytes: 3), .badRouteCount(-1),
        .badPointCount(route: 0, count: -2), .badOpening(route: 0, opening: -1), .badFlag(route: 0, value: 2),
        .exitOutsidePoints(route: 0, exitIndex: 3, pointCount: 3), .notFinite(route: 1),
    ]
    for error in errors {
        #expect(error.description.hasPrefix("the maze routes file") || error.description.hasPrefix("route "))
        #expect(error.description.contains("maze routes file"))
    }
}
