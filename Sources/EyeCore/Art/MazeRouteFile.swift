import Foundation

public enum MazeRouteFileError: Error, CustomStringConvertible, Equatable {
    case wrongMagic
    case unknownVersion(UInt32)
    case truncated
    case overLong(extraBytes: Int)
    case badRouteCount(Int)
    case badPointCount(route: Int, count: Int)
    case badOpening(route: Int, opening: Int)
    case badFlag(route: Int, value: UInt8)
    case exitOutsidePoints(route: Int, exitIndex: Int, pointCount: Int)
    case notFinite(route: Int)

    public var description: String {
        switch self {
        case .wrongMagic:
            "the maze routes file does not start with its magic number"
        case .unknownVersion(let version):
            "the maze routes file is of version \(version), not \(MazeRouteFile.version)"
        case .truncated:
            "the maze routes file ends too soon"
        case .overLong(let extra):
            "the maze routes file has \(extra) bytes after its last route"
        case .badRouteCount(let count):
            "the maze routes file says it holds \(count) routes"
        case .badPointCount(let route, let count):
            "route \(route) of the maze routes file says it has \(count) points"
        case .badOpening(let route, let opening):
            "route \(route) of the maze routes file leaves by opening \(opening)"
        case .badFlag(let route, let value):
            "route \(route) of the maze routes file has \(value) for whether it is a second route"
        case .exitOutsidePoints(let route, let exitIndex, let pointCount):
            "route \(route) of the maze routes file has its exit at point \(exitIndex) of \(pointCount)"
        case .notFinite(let route):
            "route \(route) of the maze routes file has a value that is not finite"
        }
    }
}

/// The routes through the eye's maze as one compact binary file, so that the app can ship them
/// worked out ahead of time rather than search for them at every launch.
///
/// All values are little-endian. The file is the four bytes of `magic`, then `version` and the
/// number of routes, each a 32-bit integer. Each route follows in turn: its `opening` (Int32), its
/// `isAlternative` (one byte, 0 or 1), its `exitIndex` (Int32), its `spacing` (Float32), its number
/// of points (Int32), and then its points, each an x and a y as Float32. Nothing follows the last
/// route. Floats are written bit for bit, so decoding gives back exactly what was encoded.
public enum MazeRouteFile {
    /// The first four bytes of every file: "EYMR".
    public static let magic: [UInt8] = Array("EYMR".utf8)

    /// The version of the format that `encode` writes and `decode` reads.
    public static let version: UInt32 = 1

    /// The most routes a file may say it holds, far more than any eye has: more is not a file of routes.
    public static let mostRoutes = 1 << 16

    /// The most points a route may say it has, far more than any route needs.
    public static let mostPoints = 1 << 20

    /// The bytes of the header: the magic, the version and the number of routes.
    private static let headerSize = 12

    /// The bytes of a route before its points.
    private static let routeHeaderSize = 17

    /// The bytes of one point.
    private static let pointSize = 8

    /// `routes` as a file's bytes.
    public static func encode(_ routes: [MazeRoute]) -> Data {
        var data = Data(magic)
        data.reserveCapacity(headerSize + routes.reduce(0) { $0 + routeHeaderSize + $1.points.count * pointSize })
        func append(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(version)
        append(UInt32(truncatingIfNeeded: routes.count))
        for route in routes {
            append(UInt32(truncatingIfNeeded: route.opening))
            data.append(route.isAlternative ? 1 : 0)
            append(UInt32(truncatingIfNeeded: route.exitIndex))
            append(route.spacing.bitPattern)
            append(UInt32(truncatingIfNeeded: route.points.count))
            for point in route.points {
                append(point.x.bitPattern)
                append(point.y.bitPattern)
            }
        }
        return data
    }

    /// The routes in a file's bytes.
    ///
    /// Throws a `MazeRouteFileError` if the bytes are not such a file: a wrong magic number or an
    /// unknown version, too few or too many bytes, a number of routes or points that is negative or
    /// beyond `mostRoutes` or `mostPoints`, a negative opening, a flag other than 0 or 1, an exit
    /// index that is not one of the route's points, or a spacing or a point that is not finite.
    public static func decode(_ data: Data) throws -> [MazeRoute] {
        let bytes = [UInt8](data)
        var offset = 0
        func readUInt32() throws -> UInt32 {
            guard bytes.count - offset >= 4 else { throw MazeRouteFileError.truncated }
            var value: UInt32 = 0
            for k in 0 ..< 4 {
                value |= UInt32(bytes[offset + k]) << (8 * k)
            }
            offset += 4
            return value
        }
        func readInt32() throws -> Int {
            Int(Int32(bitPattern: try readUInt32()))
        }
        func readFloat() throws -> Float {
            Float(bitPattern: try readUInt32())
        }
        func readByte() throws -> UInt8 {
            guard offset < bytes.count else { throw MazeRouteFileError.truncated }
            offset += 1
            return bytes[offset - 1]
        }

        guard bytes.count >= magic.count else { throw MazeRouteFileError.truncated }
        guard Array(bytes[0 ..< magic.count]) == magic else { throw MazeRouteFileError.wrongMagic }
        offset = magic.count
        let fileVersion = try readUInt32()
        guard fileVersion == version else { throw MazeRouteFileError.unknownVersion(fileVersion) }
        let count = try readInt32()
        guard count >= 0, count <= mostRoutes else {
            throw MazeRouteFileError.badRouteCount(count)
        }

        var routes: [MazeRoute] = []
        routes.reserveCapacity(count)
        for route in 0 ..< count {
            let opening = try readInt32()
            let flag = try readByte()
            let exitIndex = try readInt32()
            let spacing = try readFloat()
            let pointCount = try readInt32()
            guard opening >= 0 else { throw MazeRouteFileError.badOpening(route: route, opening: opening) }
            guard flag <= 1 else { throw MazeRouteFileError.badFlag(route: route, value: flag) }
            guard pointCount >= 0, pointCount <= mostPoints else {
                throw MazeRouteFileError.badPointCount(route: route, count: pointCount)
            }
            guard pointCount <= (bytes.count - offset) / pointSize else { throw MazeRouteFileError.truncated }
            guard (0 ..< pointCount).contains(exitIndex) else {
                throw MazeRouteFileError.exitOutsidePoints(route: route, exitIndex: exitIndex, pointCount: pointCount)
            }
            guard spacing.isFinite else { throw MazeRouteFileError.notFinite(route: route) }
            var points: [SIMD2<Float>] = []
            points.reserveCapacity(pointCount)
            for _ in 0 ..< pointCount {
                let point = SIMD2(try readFloat(), try readFloat())
                guard point.x.isFinite, point.y.isFinite else { throw MazeRouteFileError.notFinite(route: route) }
                points.append(point)
            }
            routes.append(MazeRoute(
                points: points,
                spacing: spacing,
                exitIndex: exitIndex,
                opening: opening,
                isAlternative: flag == 1
            ))
        }
        guard offset == bytes.count else { throw MazeRouteFileError.overLong(extraBytes: bytes.count - offset) }
        return routes
    }
}
