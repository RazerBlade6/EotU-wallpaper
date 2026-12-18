@testable import EyeOfTheUniverse
import EyeCore
import EyeRender
import Metal
import Synchronization
import Testing

private struct StencilFailure: Error {}

@MainActor
private func makeRenderer() throws -> (Renderer, any MTLDevice) {
    let device = try #require(MTLCreateSystemDefaultDevice())
    return (try Renderer(device: device), device)
}

@MainActor
@Test func aFailingStencilLeavesTheRendererWithoutAField() async throws {
    let (renderer, device) = try makeRenderer()
    let loader = DistanceFieldLoader(renderer: renderer, device: device, loadMask: { throw StencilFailure() })
    #expect(loader.state == .idle)

    var handedOn = 0
    loader.onSpokePoints = { _ in handedOn += 1 }
    loader.start()
    #expect(loader.state == .loading)
    await loader.waitUntilFinished()

    guard case .failed = loader.state else {
        Issue.record("the state is \(loader.state), not failed")
        return
    }
    #expect(!renderer.hasDistanceField)
    #expect(loader.spokePoints.isEmpty)
    #expect(handedOn == 0)
}

@MainActor
@Test func theRealStencilGivesTheRendererItsField() async throws {
    let (renderer, device) = try makeRenderer()
    let loads = Mutex(0)
    var lines: [String] = []
    let loader = DistanceFieldLoader(
        renderer: renderer,
        device: device,
        loadMask: {
            loads.withLock { $0 += 1 }
            return try EyeStencil.loadMask()
        },
        printsStats: true,
        output: { lines.append($0) }
    )

    var handedOn: [[SIMD2<Float>]] = []
    loader.onSpokePoints = { handedOn.append($0) }
    #expect(loader.spokePoints.isEmpty)

    loader.start()
    // Only the first call does anything.
    loader.start()
    await loader.waitUntilFinished()
    #expect(loader.state == .ready)
    #expect(renderer.hasDistanceField)
    // The points on the spokes are kept and handed on once, with the field.
    let expected = SpokePoints.points(in: try EyeStencil.loadMask(), geometry: EyeArt.geometry)
    #expect(loader.spokePoints.count == SpokePoints.limit)
    #expect(loader.spokePoints == expected)
    #expect(handedOn == [expected])

    loader.start()
    await loader.waitUntilFinished()
    #expect(loader.state == .ready)
    #expect(loads.withLock { $0 } == 1)
    #expect(lines.count == 1)
    #expect(lines.first?.hasPrefix("distance field: made in ") == true)
    #expect(lines.first?.hasSuffix(" ms into launch") == true)
}

@Test func distanceFieldStatsLineHasTheAgreedShape() {
    let line = DistanceFieldLoader.statsLine(
        decode: .milliseconds(9.9),
        transform: .milliseconds(16.8),
        texture: .milliseconds(1.3),
        intoLaunch: .milliseconds(35)
    )
    #expect(line == "distance field: made in 28.0 ms (decode 9.9, transform 16.8, texture 1.3), ready 35.0 ms into launch")
}
