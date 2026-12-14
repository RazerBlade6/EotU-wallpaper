@testable import EyeOfTheUniverse
import EyeCore
import EyeRender
import Metal
import Testing

private struct Stencil: Sendable {
    var mask: AlphaMask
    var field: DistanceField
}

/// The real stencil and its distance field, made once and shared by the tests in this file.
private let stencil = Result<Stencil, any Error> {
    let mask = try EyeStencil.loadMask()
    return Stencil(mask: mask, field: DistanceField(mask: mask))
}

/// Renders the eye at rest from the real stencil through the real pipeline, and checks its area,
/// its hole and where its deepest point lands.
@MainActor
private func checkRestingEye(width: Int, height: Int) throws {
    let stencil = try stencil.get()
    let device = try #require(MTLCreateSystemDefaultDevice())
    let renderer = try Renderer(device: device)
    try renderer.setDistanceField(DistanceFieldTexture.make(from: stencil.field, device: device))
    let scene = SceneState.rest
    let frame = try RenderedFrame.render(renderer, scene: scene, width: width, height: height)
    try frame.dumpIfRequested(as: "m4.2-\(width)x\(height).png")

    let uniforms = SceneUniforms(scene: scene, geometry: EyeArt.geometry, width: width, height: height)
    // Drawable pixels per source pixel.
    let scale = uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel
    let centre = SIMD2(Float(width), Float(height)) / 2

    // A flat silhouette: every pixel is the eye's colour or black.
    var coloured = 0
    var other = 0
    for y in 0 ..< height {
        for x in 0 ..< width {
            let pixel = frame[x, y]
            if pixel.has(scene.colour) {
                coloured += 1
            } else if !pixel.isBlack {
                other += 1
            }
        }
    }
    #expect(other == 0)

    // The area matches the mask's coverage, scaled to the drawable.
    let coverage = stencil.mask.coverage.reduce(0.0) { $0 + Double($1) } / 255
    let expectedArea = coverage * Double(scale * scale)
    #expect(abs(Double(coloured) - expectedArea) <= 0.03 * expectedArea,
            "\(coloured) coloured pixels against an expected area of \(expectedArea)")

    // The hole is at the centre of the target.
    #expect(frame[width / 2, height / 2].isBlack)
    let holeReach = 0.8 * EyeArt.holeRadius * scale
    var inHole = 0
    var notBlackInHole = 0
    for y in 0 ..< height {
        for x in 0 ..< width {
            let offset = SIMD2(Float(x) + 0.5, Float(y) + 0.5) - centre
            guard (offset * offset).sum().squareRoot() <= holeReach else { continue }
            inHole += 1
            if !frame[x, y].isBlack { notBlackInHole += 1 }
        }
    }
    #expect(inHole > 0)
    #expect(notBlackInHole == 0, "\(notBlackInHole) of \(inHole) pixels in the hole are not black")

    // The source pixel deepest inside the eye lands on a coloured pixel, through the uniforms' mapping.
    let field = stencil.field
    let deepest = try #require(field.distances.indices.min { field.distances[$0] < field.distances[$1] })
    let source = SIMD2(Float(deepest % field.width) + 0.5, Float(deepest / field.width) + 0.5)
    let offset = (source - uniforms.artCentre) * uniforms.unitsPerSourcePixel
    let scenePosition = SIMD2(offset.x, -offset.y)
    let drawable = centre + SIMD2(scenePosition.x, -scenePosition.y) * uniforms.pixelsPerUnit
    let x = Int(drawable.x.rounded(.down))
    let y = Int(drawable.y.rounded(.down))
    try #require((0 ..< width).contains(x) && (0 ..< height).contains(y))
    #expect(frame[x, y].has(scene.colour), "deepest source pixel \(source) maps to (\(x), \(y))")
}

@MainActor
@Test func restingEyeOnALandscapeTarget() throws {
    try checkRestingEye(width: 720, height: 450)
}

@MainActor
@Test func restingEyeOnAPortraitTarget() throws {
    try checkRestingEye(width: 450, height: 720)
}
