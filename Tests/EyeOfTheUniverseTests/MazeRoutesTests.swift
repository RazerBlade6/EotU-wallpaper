@testable import EyeOfTheUniverse
import CoreGraphics
import EyeCore
import EyeRender
import Foundation
import ImageIO
import Metal
import Testing
import UniformTypeIdentifiers

private struct Routes: Sendable {
    var mask: AlphaMask
    var routes: [MazeRoute]
}

/// The real stencil and the routes `MazePaths` finds through its maze, made once and shared by the
/// tests in this file.
private let made = Result<Routes, any Error> {
    let mask = try EyeStencil.loadMask()
    let routes = MazePaths.routes(in: mask, field: DistanceField(mask: mask), geometry: EyeArt.geometry)
    return Routes(mask: mask, routes: routes)
}

private struct RoutesFailure: Error {}

/// Point `point`, in eye units, back in source pixels, where the renderer draws it.
private func source(of point: SIMD2<Float>) -> SIMD2<Float> {
    EyeArt.centre + SIMD2(point.x, -point.y) * EyeArt.radius
}

/// The distance of `point`, in eye units, from the eye's centre, in source pixels.
private func sourceRadius(of point: SIMD2<Float>) -> Float {
    (point * point).sum().squareRoot() * EyeArt.radius
}

// MARK: The baked file

@Test func theBakedRoutesAreTheOnesTheSearchFinds() throws {
    let baked = try EyeStencil.loadMazeRoutes()
    let routes = try made.get().routes
    // Exactly, bit for bit: the file is the search's output, encoded without loss.
    #expect(
        baked == routes,
        "the bundled maze-routes.bin is not what the search finds now; run scripts/bake-maze-routes.sh"
    )
}

// MARK: The routes through the real stencil

@Test func theRealStencilHasFortyEightRoutesTwentyEightOfThemFirst() throws {
    let routes = try made.get().routes
    #expect(routes.count == MazePaths.routeLimit)
    let firsts = routes.filter { !$0.isAlternative }
    #expect(firsts.count == 28)
    // The first routes come first, one to each opening, in the openings' order.
    #expect(routes.prefix(firsts.count).allSatisfy { !$0.isAlternative })
    let openings = firsts.map(\.opening)
    #expect(openings == openings.sorted() && Set(openings).count == openings.count)
    // Every second route shares its opening with a first route.
    for route in routes where route.isAlternative {
        #expect(openings.contains(route.opening), "opening \(route.opening)")
    }
}

@Test func everyRealRouteRunsFromTheHoleOutPastTheRim() throws {
    let routes = try made.get().routes
    for (k, route) in routes.enumerated() {
        let spacing = route.spacing * EyeArt.radius
        let first = sourceRadius(of: route.points[0])
        #expect(first >= EyeArt.holeRadius && first <= EyeArt.holeRadius + spacing, "route \(k) starts at \(first)")
        guard route.exitIndex > 0, route.exitIndex < route.points.count else {
            Issue.record("route \(k): exit index \(route.exitIndex) of \(route.points.count)")
            continue
        }
        let exit = sourceRadius(of: route.points[route.exitIndex])
        #expect(abs(exit - EyeArt.rimRadius) <= 4, "route \(k) leaves the maze at \(exit)")
        let end = sourceRadius(of: route.points[route.points.count - 1])
        #expect(end > EyeArt.rimRadius + MazePaths.exitMargin, "route \(k) ends at \(end)")
        // Evenly spaced, as in the hand-made mazes: no further apart than the spacing, and no
        // nearer than the spacing over √2, across a right-angled corner.
        for (a, b) in zip(route.points, route.points.dropFirst()) {
            let gap = ((a - b) * (a - b)).sum().squareRoot() * EyeArt.radius
            #expect(
                gap <= spacing * (1 + 1e-4) && gap >= spacing / Float(2).squareRoot() * (1 - 1e-4),
                "route \(k): points \(gap) apart, spacing \(spacing)"
            )
        }
    }
}

@Test func everyPointOfARealRouteIsOnAChannel() throws {
    let made = try made.get()
    let mask = made.mask
    for (k, route) in made.routes.enumerated() {
        var misses = 0
        for point in route.points {
            let pixel = source(of: point)
            let x = Int(pixel.x.rounded(.down))
            let y = Int(pixel.y.rounded(.down))
            guard (0 ..< mask.width).contains(x), (0 ..< mask.height).contains(y),
                  mask.coverage[y * mask.width + x] < SpokePoints.coverageThreshold
            else {
                misses += 1
                continue
            }
        }
        #expect(misses == 0, "route \(k): \(misses) of \(route.points.count) points off the channels")
    }
}

// MARK: The loader

@MainActor
@Test func theLoaderDeliversTheBakedRoutesWithTheField() async throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let renderer = try Renderer(device: device)
    let loader = DistanceFieldLoader(renderer: renderer, device: device)
    var order: [String] = []
    var handedOn: [[MazeRoute]] = []
    loader.onSpokePoints = { _ in order.append("points") }
    loader.onMazeRoutes = { routes in
        order.append("routes")
        handedOn.append(routes)
    }
    #expect(loader.mazeRoutes.isEmpty)

    loader.start()
    await loader.waitUntilFinished()
    #expect(loader.state == .ready)
    #expect(renderer.hasDistanceField)
    let baked = try EyeStencil.loadMazeRoutes()
    #expect(baked.count == MazePaths.routeLimit)
    #expect(loader.mazeRoutes == baked)
    #expect(handedOn == [baked])
    #expect(order == ["points", "routes"])
}

@MainActor
@Test func theDriverHandsTheLoadersRoutesToTheDirector() async throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let renderer = try Renderer(device: device)
    let loader = DistanceFieldLoader(renderer: renderer, device: device)
    // A voice, which launches the beams.
    let singing = AudioFeatures(level: 0, bass: 0, mid: 0, high: 0, beat: 0, drama: 0, isSilent: false, voice: 0.6)
    let driver = SceneDriver { singing }
    // As the app delegate wires them: the routes the loader has now, and those it hands on later.
    driver.mazeRoutes = loader.mazeRoutes
    loader.onMazeRoutes = { [weak driver] routes in driver?.mazeRoutes = routes }
    #expect(driver.live.director.mazeRoutes.isEmpty)

    loader.start()
    await loader.waitUntilFinished()
    let baked = try EyeStencil.loadMazeRoutes()
    #expect(driver.mazeRoutes == baked)
    #expect(driver.live.director.mazeRoutes == baked)
    // And the voice's beams run on them.
    for index in 0 ..< 120 {
        _ = driver.scene(at: Double(index) / 60)
    }
    #expect(driver.live.director.beamCount > 0)
}

@MainActor
@Test func aMissingOrBrokenRoutesFileLeavesTheRoutesEmptyButNotTheField() async throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let failures: [@Sendable () throws -> [MazeRoute]] = [
        { throw EyeStencilError.missingMazeRoutes },
        { try MazeRouteFile.decode(Data("not a routes file".utf8)) },
    ]
    for loadMazeRoutes in failures {
        let renderer = try Renderer(device: device)
        let loader = DistanceFieldLoader(renderer: renderer, device: device, loadMazeRoutes: loadMazeRoutes)
        var points = 0
        var routes = 0
        loader.onSpokePoints = { _ in points += 1 }
        loader.onMazeRoutes = { _ in routes += 1 }
        loader.start()
        await loader.waitUntilFinished()
        #expect(loader.state == .ready)
        #expect(renderer.hasDistanceField)
        #expect(!loader.spokePoints.isEmpty)
        #expect(points == 1)
        #expect(loader.mazeRoutes.isEmpty)
        #expect(routes == 0)
    }
}

@MainActor
@Test func aFailingStencilHasNoRoutes() async throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let renderer = try Renderer(device: device)
    let loader = DistanceFieldLoader(renderer: renderer, device: device, loadMask: { throw RoutesFailure() })
    var handedOn = 0
    loader.onMazeRoutes = { _ in handedOn += 1 }
    loader.start()
    await loader.waitUntilFinished()
    guard case .failed = loader.state else {
        Issue.record("the state is \(loader.state), not failed")
        return
    }
    #expect(loader.mazeRoutes.isEmpty)
    #expect(handedOn == 0)
}

// MARK: Baking

/// A new, empty directory for a test to write into.
private func scratchDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(
        path: "maze-bake-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

@Test func bakingWritesAFileThatDecodesToTheRoutes() throws {
    let directory = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "maze-routes.bin", directoryHint: .notDirectory)
    let mask = try made.get().mask
    #expect(MazeBake.run(to: url, loadStencil: { mask }) == 0)
    let written = try MazeRouteFile.decode(Data(contentsOf: url))
    #expect(written == (try made.get().routes))
}

@Test func bakingFromAFailingStencilWritesNothing() throws {
    let directory = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "maze-routes.bin", directoryHint: .notDirectory)
    #expect(MazeBake.run(to: url, loadStencil: { throw RoutesFailure() }) == 1)
    // A stencil of the wrong size fails its check; a blank one of the right size has no maze.
    let wrongSize = AlphaMask(width: 2, height: 1, coverage: [0, 255])
    #expect(MazeBake.run(to: url, loadStencil: { wrongSize }) == 1)
    let count = EyeArt.width * EyeArt.height
    let solid = AlphaMask(
        width: EyeArt.width, height: EyeArt.height, coverage: (0 ..< count).map { $0 == 0 ? 0 : 255 }
    )
    #expect(MazeBake.run(to: url, loadStencil: { solid }) == 1)
    #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
}

// MARK: Looking at them

/// The routes drawn over the artwork's central square, the rim circle and the first 150 pixels
/// beyond it, at twice the size, for looking at by eye: covered pixels dim violet, channels near
/// black, the first routes in bright colours and the second routes white, from their final points.
/// Written only when frames are being dumped.
@Test func dumpTheMazeRoutes() throws {
    guard let path = ProcessInfo.processInfo.environment[RenderedFrame.dumpVariable], !path.isEmpty else { return }
    let made = try made.get()
    let mask = made.mask
    let scale = 2
    let half = Int(EyeArt.rimRadius) + 150
    let left = Int(EyeArt.centre.x) - half
    let top = Int(EyeArt.centre.y) - half
    let side = 2 * half * scale
    var bytes = [UInt8](repeating: 255, count: side * side * 4)
    func put(_ x: Int, _ y: Int, _ colour: (UInt8, UInt8, UInt8)) {
        guard x >= 0, y >= 0, x < side, y < side else { return }
        let index = (y * side + x) * 4
        bytes[index] = colour.0
        bytes[index + 1] = colour.1
        bytes[index + 2] = colour.2
    }
    for y in 0 ..< side {
        for x in 0 ..< side {
            let sourceX = left + x / scale
            let sourceY = top + y / scale
            let inside = (0 ..< mask.width).contains(sourceX) && (0 ..< mask.height).contains(sourceY)
            let covered = inside && mask.coverage[sourceY * mask.width + sourceX] >= SpokePoints.coverageThreshold
            put(x, y, covered ? (70, 50, 110) : (10, 10, 10))
        }
    }
    let firsts = made.routes.filter { !$0.isAlternative }.count
    func hue(_ k: Int) -> (UInt8, UInt8, UInt8) {
        // Neighbouring routes far apart in hue.
        let h = Double(k * 7 % max(firsts, 1)) / Double(max(firsts, 1)) * 6
        let f = h - h.rounded(.down)
        let up = UInt8(255 * f)
        let down = UInt8(255 * (1 - f))
        switch Int(h) % 6 {
        case 0: return (255, up, 60)
        case 1: return (down, 255, 60)
        case 2: return (60, 255, up)
        case 3: return (60, down, 255)
        case 4: return (up, 60, 255)
        default: return (255, 60, down)
        }
    }
    // The second routes first, so the first routes are drawn over them where they meet.
    let drawn = made.routes.enumerated().sorted { ($0.element.isAlternative ? 0 : 1) < ($1.element.isAlternative ? 0 : 1) }
    for (k, route) in drawn {
        let colour = route.isAlternative ? (255, 255, 255) : hue(k)
        for (a, b) in zip(route.points, route.points.dropFirst()) {
            let from = (source(of: a) - SIMD2(Float(left), Float(top))) * Float(scale)
            let to = (source(of: b) - SIMD2(Float(left), Float(top))) * Float(scale)
            let steps = max(Int(((to - from) * (to - from)).sum().squareRoot() * 2), 1)
            for s in 0 ... steps {
                let p = from + (to - from) * (Float(s) / Float(steps))
                put(Int(p.x.rounded(.down)), Int(p.y.rounded(.down)), colour)
            }
        }
    }

    let directory = URL(filePath: path, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let image = try #require(CGImage(
        width: side,
        height: side,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: side * 4,
        space: space,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    ))
    let url = directory.appending(path: "maze-routes.png", directoryHint: .notDirectory)
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination), "could not write \(url.path(percentEncoded: false))")
}
