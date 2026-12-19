@testable import EyeOfTheUniverse
import EyeCore
import EyeRender
import Foundation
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

/// The eye at rest without its glow or its rays, so that every pixel's brightness is the eye's
/// coverage alone.
private let restWithoutGlow: SceneState = {
    var scene = SceneState.rest
    scene.haloStrength = 0
    scene.hazeStrength = 0
    scene.rayStrength = 0
    return scene
}()

/// The eye at rest, glow and all, without its rays, for the checks against the reference under its
/// bounds for the glow.
private let restWithoutRays: SceneState = {
    var scene = SceneState.rest
    scene.rayStrength = 0
    return scene
}()

/// The real stencil drawn through the real pipeline, with what the checks need beside it.
private struct StencilFrame {
    let frame: RenderedFrame
    let scene: SceneState
    let uniforms: SceneUniforms
    /// The field as the renderer's texture holds it, for the reference.
    let field: StoredField

    var width: Int { frame.width }
    var height: Int { frame.height }
    /// Drawable pixels per source pixel.
    var scale: Double { Double(uniforms.pixelsPerUnit) * Double(uniforms.unitsPerSourcePixel) }

    func coverage(x: Int, y: Int) -> Double {
        frame.coverage(x: x, y: y, of: scene.colour)
    }

    func brightness(x: Int, y: Int) -> Double {
        frame.brightness(x: x, y: y, of: scene.colour)
    }

    /// The largest difference between any pixel's coverage and the reference's.
    func worstDifferenceFromTheReference() -> Double {
        let reference = ReferenceCoverage(field: field, uniforms: uniforms)
        var worst = 0.0
        for y in 0 ..< height {
            for x in 0 ..< width {
                worst = max(worst, abs(coverage(x: x, y: y) - reference[x, y]))
            }
        }
        return worst
    }

    /// The largest differences between any pixel's brightness and the reference's: over the pixels
    /// the reference has no coverage of at all, and over the rest.
    func worstBrightnessDifferences(from reference: ReferenceCoverage) -> (uncovered: Double, covered: Double) {
        var uncovered = 0.0
        var covered = 0.0
        for y in 0 ..< height {
            for x in 0 ..< width {
                let difference = abs(brightness(x: x, y: y) - reference.brightness(x: x, y: y))
                if reference[x, y] == 0 {
                    uncovered = max(uncovered, difference)
                } else {
                    covered = max(covered, difference)
                }
            }
        }
        return (uncovered, covered)
    }
}

/// Renders `scene` from the real stencil at `width` x `height`.
@MainActor
private func renderStencil(_ scene: SceneState, width: Int, height: Int) throws -> StencilFrame {
    let stencil = try stencil.get()
    let device = try #require(MTLCreateSystemDefaultDevice())
    let renderer = try Renderer(device: device)
    let texture = try DistanceFieldTexture.make(from: stencil.field, device: device)
    try renderer.setDistanceField(texture)
    return try StencilFrame(
        frame: RenderedFrame.render(renderer, scene: scene, width: width, height: height),
        scene: scene,
        uniforms: SceneUniforms(scene: scene, geometry: EyeArt.geometry, width: width, height: height),
        field: StoredField(texture)
    )
}

/// Renders the eye at rest without its glow and checks every pixel against the reference, its area
/// and its hole.
@MainActor
@discardableResult
private func checkRestingEye(width: Int, height: Int, edgeSamples: UInt32) throws -> StencilFrame {
    let stencil = try stencil.get()
    let rendered = try renderStencil(restWithoutGlow, width: width, height: height)
    #expect(rendered.uniforms.edgeSamples == edgeSamples)

    // Every pixel as the reference has it.
    let worst = rendered.worstDifferenceFromTheReference()
    #expect(worst <= 0.03, "coverage off the reference by up to \(worst)")

    // The area matches the mask's coverage, scaled to the drawable.
    var area = 0.0
    for y in 0 ..< height {
        for x in 0 ..< width {
            area += rendered.coverage(x: x, y: y)
        }
    }
    let maskArea = stencil.mask.coverage.reduce(0.0) { $0 + Double($1) } / 255
    let expectedArea = maskArea * rendered.scale * rendered.scale
    #expect(abs(area / expectedArea - 1) <= 0.015, "area \(area) against an expected \(expectedArea)")

    // The hole is at the centre of the target: everything well inside it is black.
    let centre = SIMD2(Double(width), Double(height)) / 2
    let holeReach = 0.8 * Double(EyeArt.holeRadius) * rendered.scale
    var inHole = 0
    var notBlackInHole = 0
    for y in 0 ..< height {
        for x in 0 ..< width {
            let offset = SIMD2(Double(x) + 0.5, Double(y) + 0.5) - centre
            guard (offset * offset).sum().squareRoot() <= holeReach else { continue }
            inHole += 1
            if !rendered.frame[x, y].isBlack { notBlackInHole += 1 }
        }
    }
    #expect(inHole > 0)
    #expect(notBlackInHole == 0, "\(notBlackInHole) of \(inHole) pixels in the hole are not black")
    return rendered
}

@MainActor
@Test func restingEyeOnALandscapeTarget() throws {
    try checkRestingEye(width: 720, height: 450, edgeSamples: 4)
}

@MainActor
@Test func restingEyeOnAPortraitTarget() throws {
    try checkRestingEye(width: 450, height: 720, edgeSamples: 4)
}

@MainActor
@Test func restingEyeOnALargeTarget() throws {
    let rendered = try checkRestingEye(width: 1600, height: 1000, edgeSamples: 3)

    // The source pixel deepest inside the eye lands on a covered pixel, through the uniforms' mapping.
    let uniforms = rendered.uniforms
    let field = try stencil.get().field
    let deepest = try #require(field.distances.indices.min { field.distances[$0] < field.distances[$1] })
    let source = SIMD2(Float(deepest % field.width) + 0.5, Float(deepest / field.width) + 0.5)
    let offset = (source - uniforms.artCentre) * uniforms.unitsPerSourcePixel
    let scenePosition = SIMD2(offset.x, -offset.y)
    let drawable = uniforms.resolution / 2 + SIMD2(scenePosition.x, -scenePosition.y) * uniforms.pixelsPerUnit
    let x = Int(drawable.x.rounded(.down))
    let y = Int(drawable.y.rounded(.down))
    try #require((0 ..< rendered.width).contains(x) && (0 ..< rendered.height).contains(y))
    let coverage = rendered.coverage(x: x, y: y)
    #expect(coverage >= 0.99, "deepest source pixel \(source) maps to (\(x), \(y)), coverage \(coverage)")
}

@MainActor
@Test func eyeLargerThanTheFrameMatchesTheReference() throws {
    let scene = SceneState(eyeScale: 2.2, colour: SceneState.rest.colour)
    let rendered = try renderStencil(scene, width: 1000, height: 1000)
    #expect(rendered.uniforms.edgeSamples == 1)
    let worst = rendered.worstDifferenceFromTheReference()
    #expect(worst <= 0.03, "coverage off the reference by up to \(worst)")
}

@MainActor
@Test func eyeIsScaledToEachDisplay() throws {
    /// The extents of the pixels more than half covered, left, right, up and down of the target's
    /// centre, in scene units.
    struct Extents {
        var sides: SIMD4<Double>
        var pixelsPerUnit: Double
    }
    func extents(width: Int, height: Int) throws -> Extents {
        let rendered = try renderStencil(restWithoutGlow, width: width, height: height)
        var low = SIMD2(Int.max, Int.max)
        var high = SIMD2(Int.min, Int.min)
        for y in 0 ..< height {
            for x in 0 ..< width where rendered.coverage(x: x, y: y) > 0.5 {
                low = pointwiseMin(low, SIMD2(x, y))
                high = pointwiseMax(high, SIMD2(x, y))
            }
        }
        let pixelsPerUnit = Double(rendered.uniforms.pixelsPerUnit)
        let centre = SIMD2(Double(width), Double(height)) / 2
        return Extents(
            sides: SIMD4(
                centre.x - Double(low.x),
                Double(high.x + 1) - centre.x,
                centre.y - Double(low.y),
                Double(high.y + 1) - centre.y
            ) / pixelsPerUnit,
            pixelsPerUnit: pixelsPerUnit
        )
    }

    let sizes = [(1600, 1000), (1000, 1600), (1200, 1200)]
    let measured = try sizes.map { try extents(width: $0.0, height: $0.1) }
    for a in 0 ..< measured.count {
        for b in a + 1 ..< measured.count {
            // A pixel and a half of the coarser target.
            let tolerance = 1.5 / min(measured[a].pixelsPerUnit, measured[b].pixelsPerUnit)
            let difference = measured[a].sides - measured[b].sides
            let largest = (0 ..< 4).map { abs(difference[$0]) }.max() ?? 0
            #expect(
                largest <= tolerance,
                "\(sizes[a]) against \(sizes[b]): extents \(measured[a].sides) and \(measured[b].sides)"
            )
        }
    }
}

/// Renders the eye at rest, glow and all but without its rays, and checks every pixel's brightness
/// against the reference: within 0.005 where the reference has no coverage at all, and within 0.03
/// elsewhere.
@MainActor
@discardableResult
private func checkGlowingEye(width: Int, height: Int) throws -> (rendered: StencilFrame, reference: ReferenceCoverage) {
    let rendered = try renderStencil(restWithoutRays, width: width, height: height)
    try rendered.frame.dumpIfRequested(as: "m4.4-\(width)x\(height).png")
    #expect(rendered.uniforms.haloStrength == SceneState.rest.haloStrength)
    #expect(rendered.uniforms.hazeStrength == SceneState.rest.hazeStrength)
    #expect(rendered.uniforms.holeRadius == EyeArt.holeRadius)
    #expect(rendered.uniforms.rimRadius == EyeArt.rimRadius)
    let reference = ReferenceCoverage(field: rendered.field, uniforms: rendered.uniforms)
    let worst = rendered.worstBrightnessDifferences(from: reference)
    #expect(worst.uncovered <= 0.005, "off the reference by up to \(worst.uncovered) where it has no coverage")
    #expect(worst.covered <= 0.03, "off the reference by up to \(worst.covered) elsewhere")
    return (rendered, reference)
}

@MainActor
@Test func glowingEyeOnALandscapeTarget() throws {
    try checkGlowingEye(width: 720, height: 450)
}

/// Renders the eye at rest, glow and all, and checks that the hole is fully black: every pixel within
/// 0.9 hole radii of the target's centre, which keeps a pixel's footprint clear of the hole's edge at
/// the smallest size.
@MainActor
private func checkBlackCentre(width: Int, height: Int) throws {
    let rendered = try renderStencil(.rest, width: width, height: height)
    let centre = SIMD2(Double(width), Double(height)) / 2
    let reach = 0.9 * Double(EyeArt.holeRadius) * rendered.scale
    var inHole = 0
    var notBlackInHole = 0
    for y in 0 ..< height {
        for x in 0 ..< width {
            let offset = SIMD2(Double(x) + 0.5, Double(y) + 0.5) - centre
            guard (offset * offset).sum().squareRoot() <= reach else { continue }
            inHole += 1
            if !rendered.frame[x, y].isBlack { notBlackInHole += 1 }
        }
    }
    #expect(inHole > 0)
    #expect(notBlackInHole == 0, "\(width) x \(height): \(notBlackInHole) of \(inHole) pixels in the hole are not black")
}

@MainActor
@Test func glowingEyeHasABlackCentre() throws {
    for (width, height) in [(720, 450), (450, 720), (1600, 1000)] {
        try checkBlackCentre(width: width, height: height)
    }
}

@MainActor
@Test func glowingEyeOnALargeTarget() throws {
    let (rendered, reference) = try checkGlowingEye(width: 1600, height: 1000)

    // The corners are far enough from the eye for the glow, and the rays, to have died away.
    let rest = try renderStencil(.rest, width: 1600, height: 1000)
    for (x, y) in [(0, 0), (1599, 0), (0, 999), (1599, 999)] {
        #expect(rest.frame[x, y].isBlack, "(\(x), \(y)): \(rest.frame[x, y])")
    }

    // Just beyond the rim of the eye's core, between the spokes, the haze still shows. In each eighth
    // of the circle at about 1.15 rim radii from the centre, the brightest pixel the eye does not cover:
    // the haze builds up away from the eye's edge, so it is looked for in the open, not at an edge.
    let centre = SIMD2(Double(rendered.width), Double(rendered.height)) / 2
    let radius = 1.15 * Double(EyeArt.rimRadius) * rendered.scale
    let glowBlue = Double(SceneUniforms.decode(SceneState.rest.glowColour.z))
    var found = 0
    for direction in 0 ..< 8 {
        var brightest: Double?
        for step in 0 ..< 90 {
            let angle = (Double(direction) * 45 + Double(step) * 0.5) * .pi / 180
            let x = Int((centre.x + radius * cos(angle)).rounded(.down))
            let y = Int((centre.y - radius * sin(angle)).rounded(.down))
            guard reference[x, y] == 0 else { continue }
            let level = Double(SceneUniforms.decode(Float(rendered.frame[x, y].blue) / 1023)) / glowBlue
            brightest = max(brightest ?? 0, level)
        }
        guard let brightest else { continue }
        #expect(brightest >= 0.03, "from \(direction * 45) degrees: G \(brightest) at most")
        found += 1
    }
    #expect(found == 8, "only \(found) eighths have an uncovered pixel at 1.15 rim radii")
}

/// The built-in display's drawable size, for looking at by eye. Rendered only when frames are being
/// dumped, and not compared with the reference.
@MainActor
@Test func dumpAtTheBuiltInDisplaysSize() throws {
    guard let path = ProcessInfo.processInfo.environment[RenderedFrame.dumpVariable], !path.isEmpty else { return }
    let rendered = try renderStencil(.rest, width: 3600, height: 2338)
    try rendered.frame.dumpIfRequested(as: "m4.4-3600x2338.png")
}

/// The eye at rest, glow and all but without its rays, with a wobble at fixed phases.
private let restWithAWobble: SceneState = {
    var scene = restWithoutRays
    scene.wobbleStrength = 0.012
    scene.wobblePhases = SIMD3(0.4, 2.1, 4.0)
    return scene
}()

/// Renders the eye at rest with a wobble and checks every pixel's brightness against the reference,
/// which warps every tap and the glow as the formula says: within 0.005 where the reference has no
/// coverage at all, and within 0.03 elsewhere.
@MainActor
private func checkWobblingEye(width: Int, height: Int) throws -> StencilFrame {
    let rendered = try renderStencil(restWithAWobble, width: width, height: height)
    #expect(rendered.uniforms.wobbleStrength == 0.012)
    let reference = ReferenceCoverage(field: rendered.field, uniforms: rendered.uniforms)
    let worst = rendered.worstBrightnessDifferences(from: reference)
    #expect(worst.uncovered <= 0.005, "\(width) x \(height): off the reference by up to \(worst.uncovered) where it has no coverage")
    #expect(worst.covered <= 0.03, "\(width) x \(height): off the reference by up to \(worst.covered) elsewhere")
    return rendered
}

@MainActor
@Test func wobblingEyeOnALandscapeTarget() throws {
    _ = try checkWobblingEye(width: 720, height: 450)
}

@MainActor
@Test func wobblingEyeOnALargeTargetKeepsItsHoleBlack() throws {
    let rendered = try checkWobblingEye(width: 1600, height: 1000)
    try rendered.frame.dumpIfRequested(as: "m4.5.1-wobble-1600x1000.png")

    // The wobble moves the hole by at most 0.012 scene units, about 12 source pixels, so everything
    // within 0.6 hole radii of the target's centre stays in it.
    let centre = SIMD2(Double(rendered.width), Double(rendered.height)) / 2
    let reach = 0.6 * Double(EyeArt.holeRadius) * rendered.scale
    var inHole = 0
    var notBlack = 0
    for y in 0 ..< rendered.height {
        for x in 0 ..< rendered.width {
            let offset = SIMD2(Double(x) + 0.5, Double(y) + 0.5) - centre
            guard (offset * offset).sum().squareRoot() <= reach else { continue }
            inHole += 1
            if !rendered.frame[x, y].isBlack { notBlack += 1 }
        }
    }
    #expect(inHole > 0)
    #expect(notBlack == 0, "\(notBlack) of \(inHole) pixels within 0.6 hole radii are not black")
}

/// The eye at rest, glow and all but without its rays, with four rings.
private let restWithRings: SceneState = {
    var scene = restWithoutRays
    scene.ringRadii = SIMD4(0.2, 0.45, 0.7, 0.95)
    scene.ringStrengths = SIMD4(0.035, 0.03, 0.02, 0.01)
    scene.ringWidth = 0.07
    return scene
}()

/// Renders the eye at rest with four rings and checks every pixel's brightness against the reference,
/// which pushes every tap and the glow as the formula says: within 0.005 where the reference has no
/// coverage at all, and within 0.03 elsewhere.
@MainActor
private func checkRingedEye(width: Int, height: Int) throws -> StencilFrame {
    let rendered = try renderStencil(restWithRings, width: width, height: height)
    #expect(rendered.uniforms.ringStrengths == restWithRings.ringStrengths)
    let reference = ReferenceCoverage(field: rendered.field, uniforms: rendered.uniforms)
    let worst = rendered.worstBrightnessDifferences(from: reference)
    #expect(worst.uncovered <= 0.005, "\(width) x \(height): off the reference by up to \(worst.uncovered) where it has no coverage")
    #expect(worst.covered <= 0.03, "\(width) x \(height): off the reference by up to \(worst.covered) elsewhere")
    return rendered
}

@MainActor
@Test func ringedEyeOnALandscapeTarget() throws {
    _ = try checkRingedEye(width: 720, height: 450)
}

@MainActor
@Test func ringedEyeOnALargeTarget() throws {
    let rendered = try checkRingedEye(width: 1600, height: 1000)
    try rendered.frame.dumpIfRequested(as: "m4.5.2-rings-1600x1000.png")
}

/// The eye at rest, glow and all but without its rays, with a bulge.
private let restWithABulge: SceneState = {
    var scene = restWithoutRays
    scene.bulge = 0.25
    scene.bulgeRadius = 0.3
    return scene
}()

/// Renders the eye at rest with a bulge and checks every pixel's brightness against the reference,
/// which bulges every tap and the glow as the formula says: within 0.005 where the reference has no
/// coverage at all, and within 0.03 elsewhere.
@MainActor
private func checkBulgingEye(width: Int, height: Int) throws -> StencilFrame {
    let rendered = try renderStencil(restWithABulge, width: width, height: height)
    #expect(rendered.uniforms.bulge == 0.25)
    let reference = ReferenceCoverage(field: rendered.field, uniforms: rendered.uniforms)
    let worst = rendered.worstBrightnessDifferences(from: reference)
    #expect(worst.uncovered <= 0.005, "\(width) x \(height): off the reference by up to \(worst.uncovered) where it has no coverage")
    #expect(worst.covered <= 0.03, "\(width) x \(height): off the reference by up to \(worst.covered) elsewhere")
    return rendered
}

@MainActor
@Test func bulgingEyeOnALandscapeTarget() throws {
    _ = try checkBulgingEye(width: 720, height: 450)
}

@MainActor
@Test func bulgingEyeOnALargeTargetHasALargerBlackCentre() throws {
    let rendered = try checkBulgingEye(width: 1600, height: 1000)
    try rendered.frame.dumpIfRequested(as: "m4.5.3-bulge-1600x1000.png")
    let still = try renderStencil(.rest, width: 1600, height: 1000)

    // Within 1.1 hole radii of the centre: black with the bulge, which draws the hole larger, and not
    // all black without it, where the glow comes back beyond the hole's radius.
    let centre = SIMD2(Double(rendered.width), Double(rendered.height)) / 2
    let reach = 1.1 * Double(EyeArt.holeRadius) * rendered.scale
    var inReach = 0
    var notBlackBulged = 0
    var notBlackStill = 0
    for y in 0 ..< rendered.height {
        for x in 0 ..< rendered.width {
            let offset = SIMD2(Double(x) + 0.5, Double(y) + 0.5) - centre
            guard (offset * offset).sum().squareRoot() <= reach else { continue }
            inReach += 1
            if !rendered.frame[x, y].isBlack { notBlackBulged += 1 }
            if !still.frame[x, y].isBlack { notBlackStill += 1 }
        }
    }
    #expect(inReach > 0)
    #expect(notBlackBulged == 0, "with the bulge, \(notBlackBulged) of \(inReach) pixels within 1.1 hole radii are not black")
    #expect(notBlackStill >= 1, "without the bulge, all \(inReach) pixels within 1.1 hole radii are black")
}

// MARK: - Rays

/// The largest differences between the rendered and the reference brightness, over the pixels the
/// reference has no coverage of at all and over the rest, for the real stencil drawn with `scene`.
@MainActor
private func checkRays(_ scene: SceneState, width: Int, height: Int) throws -> (uncovered: Double, covered: Double) {
    let rendered = try renderStencil(scene, width: width, height: height)
    let reference = ReferenceCoverage(field: rendered.field, uniforms: rendered.uniforms, sparks: scene.sparks)
    return rendered.worstBrightnessDifferences(from: reference)
}

@MainActor
@Test func raysOfTheRestingEyeMatchTheReference() throws {
    // The rest pose, rays and all: within 0.01 where the reference has no coverage at all, and within
    // 0.03 elsewhere.
    #expect(SceneState.rest.rayStrength > 0 && SceneState.rest.rayLength > 0)
    let worst = try checkRays(.rest, width: 720, height: 450)
    #expect(worst.uncovered <= 0.01, "off the reference by up to \(worst.uncovered) where it has no coverage")
    #expect(worst.covered <= 0.03, "off the reference by up to \(worst.covered) elsewhere")
}

@MainActor
@Test func raysBrightenTheRestingEyesSurroundings() throws {
    let rays = try renderStencil(.rest, width: 1600, height: 1000)
    let plain = try renderStencil(restWithoutRays, width: 1600, height: 1000)
    var brighter = 0
    var darkest = 0
    for y in 0 ..< rays.height {
        for x in 0 ..< rays.width {
            let difference = rays.frame[x, y].blue - plain.frame[x, y].blue
            if difference > 4 { brighter += 1 }
            darkest = min(darkest, difference)
        }
    }
    #expect(brighter >= 1000, "only \(brighter) pixels are brighter in blue by more than 4 code values")
    #expect(darkest >= -1, "a pixel is darker in blue by \(-darkest) code values with the rays")
}

/// The eye at rest with stronger, longer rays, for looking at by eye. Rendered only when frames are
/// being dumped, and not compared with the reference.
@MainActor
@Test func dumpTheRays() throws {
    guard let path = ProcessInfo.processInfo.environment[RenderedFrame.dumpVariable], !path.isEmpty else { return }
    var scene = SceneState.rest
    scene.rayStrength = 0.5
    scene.rayLength = 0.5
    let rendered = try renderStencil(scene, width: 1600, height: 1000)
    try rendered.frame.dumpIfRequested(as: "m4.6-rays-1600x1000.png")
}

// MARK: - Sparks

/// The eye at rest, rays and all, with the sparks of `ParticleSystem(seed: 1)` after a burst of 400
/// and 90 steps of 1/60 s at a flow speed of 0.6 and an emission rate of 200.
private let restWithSparks: SceneState = {
    var system = ParticleSystem(seed: 1)
    system.burst(400)
    for _ in 0 ..< 90 {
        system.advance(by: 1.0 / 60, flowSpeed: 0.6, emissionRate: 200)
    }
    var scene = SceneState.rest
    scene.sparks = system.sparks()
    return scene
}()

@MainActor
@Test func sparksAroundTheRestingEyeMatchTheReferenceAndLeaveTheCentreBlack() throws {
    // Within 0.01 where the reference has no coverage at all, and within 0.03 elsewhere.
    #expect(restWithSparks.sparkStrength == 1.5)
    let rendered = try renderStencil(restWithSparks, width: 720, height: 450)
    let reference = ReferenceCoverage(field: rendered.field, uniforms: rendered.uniforms, sparks: restWithSparks.sparks)
    let worst = rendered.worstBrightnessDifferences(from: reference)
    #expect(worst.uncovered <= 0.01, "off the reference by up to \(worst.uncovered) where it has no coverage")
    #expect(worst.covered <= 0.03, "off the reference by up to \(worst.covered) elsewhere")

    // The centre stays black, as checkBlackCentre measures it: every pixel within 0.9 hole radii.
    let centre = SIMD2(Double(rendered.width), Double(rendered.height)) / 2
    let reach = 0.9 * Double(EyeArt.holeRadius) * rendered.scale
    var inHole = 0
    var notBlackInHole = 0
    for y in 0 ..< rendered.height {
        for x in 0 ..< rendered.width {
            let offset = SIMD2(Double(x) + 0.5, Double(y) + 0.5) - centre
            guard (offset * offset).sum().squareRoot() <= reach else { continue }
            inHole += 1
            if !rendered.frame[x, y].isBlack { notBlackInHole += 1 }
        }
    }
    #expect(inHole > 0)
    #expect(notBlackInHole == 0, "\(notBlackInHole) of \(inHole) pixels in the hole are not black")
}

// MARK: - The live scene

/// The last scene of a `LiveScene` advanced at 60 frames a second for six seconds, with `features`
/// giving the features of each frame by its index.
private func liveScene(_ features: (Int) -> AudioFeatures) -> SceneState {
    var live = LiveScene()
    for frame in 0 ... 360 {
        live.advance(to: Double(frame) / 60) { features(frame) }
    }
    return live.scene
}

/// The live scene after six seconds of lively music with a beat on every thirtieth frame, and after
/// six seconds of silence, for looking at by eye. Rendered only when frames are being dumped, and not
/// compared with the reference.
@MainActor
@Test func dumpTheLiveScene() throws {
    guard let path = ProcessInfo.processInfo.environment[RenderedFrame.dumpVariable], !path.isEmpty else { return }
    let live = liveScene { frame in
        AudioFeatures(
            level: 0.8, bass: 0.7, mid: 0.5, high: 0.6,
            beat: frame % 30 == 0 ? 1 : 0, drama: 0.5, isSilent: false
        )
    }
    for (width, height) in [(1600, 1000), (3600, 2338)] {
        let rendered = try renderStencil(live, width: width, height: height)
        try rendered.frame.dumpIfRequested(as: "m5.4-live-\(width)x\(height).png")
    }

    let idle = liveScene { _ in .silent }
    let rendered = try renderStencil(idle, width: 1600, height: 1000)
    try rendered.frame.dumpIfRequested(as: "m5.4-idle-1600x1000.png")
}

// MARK: - Beams

/// The drawable position of `point`, in eye units, on a `width` x `height` target showing `scene`.
private func drawablePosition(of point: SIMD2<Float>, scene: SceneState, width: Int, height: Int) -> SIMD2<Double> {
    let pixelsPerEyeUnit = 0.5 * Double(min(width, height)) * Double(scene.eyeScale)
    return SIMD2(
        0.5 * Double(width) + Double(point.x) * pixelsPerEyeUnit,
        0.5 * Double(height) - Double(point.y) * pixelsPerEyeUnit
    )
}

/// The channels of pixel (x, y) of `frame`, decoded to linear light.
private func linearChannels(_ frame: RenderedFrame, _ x: Int, _ y: Int) -> SIMD3<Double> {
    let pixel = frame[x, y]
    return SIMD3(
        Double(SceneUniforms.decode(Float(pixel.red) / 1023)),
        Double(SceneUniforms.decode(Float(pixel.green) / 1023)),
        Double(SceneUniforms.decode(Float(pixel.blue) / 1023))
    )
}

@MainActor
@Test func aBeamInAChannelOfTheRealStencilLightsTheChannelInItsOwnColour() throws {
    let routes = try EyeStencil.loadMazeRoutes()
    let route = try #require(routes.first)
    // A segment of the first route half way along its way through the maze, between two of its
    // points, and one across the hole.
    let k = route.exitIndex / 2
    let inChannel = Spark(head: route.points[k + 1], tail: route.points[k - 1], size: 0.006, brightness: 1)
    let acrossHole = Spark(head: SIMD2(0.06, 0), tail: SIMD2(-0.06, 0), size: 0.006, brightness: 1)
    // The eye at rest, rays and all, drawn twice its size: s = 1.29.
    var plain = SceneState.rest
    plain.eyeScale = 2
    var lit = plain
    lit.beams = [inChannel, acrossHole]
    lit.beamStrength = 0.5
    let colour = SIMD3<Float>(0.9, 0.5, 0.7)
    lit.beamColour = colour
    let width = 1200
    let height = 1200
    let without = try renderStencil(plain, width: width, height: height)
    let with = try renderStencil(lit, width: width, height: height)

    // In the channel, at the segment's middle, the light the beam adds is in its colour.
    let middle = drawablePosition(of: route.points[k], scene: lit, width: width, height: height)
    let x = Int(middle.x.rounded(.down))
    let y = Int(middle.y.rounded(.down))
    let added = linearChannels(with.frame, x, y) - linearChannels(without.frame, x, y)
    let linear = SIMD3(
        Double(SceneUniforms.decode(colour.x)), Double(SceneUniforms.decode(colour.y)),
        Double(SceneUniforms.decode(colour.z))
    )
    #expect(added.x > 0.1, "(\(x), \(y)) adds \(added)")
    #expect(abs(added.x / added.z / (linear.x / linear.z) - 1) <= 0.05, "(\(x), \(y)) adds \(added)")
    #expect(abs(added.y / added.z / (linear.y / linear.z) - 1) <= 0.05, "(\(x), \(y)) adds \(added)")

    // The eye's own pixels, those well inside it, are unchanged, and so is everything beyond the
    // beam's reach, rays and all: three sigmas of 2.8 texels and a texel and a half's filtering, at two
    // source pixels a texel, and a few pixels more.
    let s = with.scale
    let reach = (3 * 2.8 + 1.5) * 2 * s + 4
    let ends = [inChannel, acrossHole].map { segment in
        (drawablePosition(of: segment.tail, scene: lit, width: width, height: height),
         drawablePosition(of: segment.head, scene: lit, width: width, height: height))
    }
    func distanceToBeams(_ p: SIMD2<Double>) -> Double {
        ends.map { tail, head in
            let along = head - tail
            let t = min(max(((p - tail) * along).sum() / (along * along).sum(), 0), 1)
            let offset = p - (tail + t * along)
            return (offset * offset).sum().squareRoot()
        }.min()!
    }
    let uniforms = with.uniforms
    var inside = 0
    var changedInside = 0
    var changedAway = 0
    var changedNear = 0
    for py in 0 ..< height {
        for px in 0 ..< width {
            let index = py * width + px
            let changed = with.frame.pixels[index] != without.frame.pixels[index]
            let p = SIMD2(Double(px) + 0.5, Double(py) + 0.5)
            let scenePosition = (p - 0.5 * SIMD2(Double(width), Double(height))) / Double(uniforms.pixelsPerUnit)
            let source = SIMD2(Double(uniforms.artCentre.x), Double(uniforms.artCentre.y))
                + scenePosition / Double(uniforms.unitsPerSourcePixel)
            if with.field.distance(x: source.x, y: source.y) * s <= -2 {
                inside += 1
                if changed { changedInside += 1 }
            } else if distanceToBeams(p) > reach {
                if changed { changedAway += 1 }
            } else if changed {
                changedNear += 1
            }
        }
    }
    #expect(inside > 1000)
    #expect(changedInside == 0, "\(changedInside) of the eye's own pixels changed")
    #expect(changedAway == 0, "\(changedAway) pixels away from the beams changed")
    #expect(changedNear > 10)

    // The hole stays black, the beam across it notwithstanding.
    let centre = SIMD2(Double(width), Double(height)) / 2
    let holeReach = 0.9 * Double(EyeArt.holeRadius) * s
    var inHole = 0
    var notBlackInHole = 0
    for py in 0 ..< height {
        for px in 0 ..< width {
            let offset = SIMD2(Double(px) + 0.5, Double(py) + 0.5) - centre
            guard (offset * offset).sum().squareRoot() <= holeReach else { continue }
            inHole += 1
            if !with.frame[px, py].isBlack { notBlackInHole += 1 }
        }
    }
    #expect(inHole > 0)
    #expect(notBlackInHole == 0, "\(notBlackInHole) of \(inHole) pixels in the hole are not black")
}

/// The Director's scene on `tuning`, with the baked routes, after `seconds` at 60 frames a second of
/// silence but for a voice that steps up to `voice` at the start and holds, so that the beams are
/// launched by an attack and then by the sustain.
private func beamScene(after seconds: Int, voice: Float = 0.6, tuning: Tuning = .defaults) throws -> SceneState {
    var director = Director(tuning: tuning)
    director.mazeRoutes = try EyeStencil.loadMazeRoutes()
    var features = AudioFeatures.silent
    features.voice = voice
    for _ in 0 ..< seconds * 60 {
        director.update(features: features, by: 1.0 / 60)
    }
    return director.scene
}

/// The beams on their routes through the real stencil, for looking at by eye: after one and two
/// seconds of a voice that steps up and holds, under a strong warp, and launched at the most the
/// tuning allows. Rendered only when frames are being dumped, and not compared with anything.
@MainActor
@Test func dumpTheBeams() throws {
    guard let path = ProcessInfo.processInfo.environment[RenderedFrame.dumpVariable], !path.isEmpty else { return }
    let width = 1800
    let height = 1169
    try renderStencil(beamScene(after: 1), width: width, height: height).frame.dumpIfRequested(as: "beams-1s.png")
    let later = try beamScene(after: 2)
    try renderStencil(later, width: width, height: height).frame.dumpIfRequested(as: "beams-2s.png")
    var warped = later
    warped.wobbleStrength = 0.03
    warped.wobblePhases = SIMD3(0.4, 2.1, 4.0)
    warped.bulge = 0.3
    warped.bulgeRadius = 0.3
    try renderStencil(warped, width: width, height: height).frame.dumpIfRequested(as: "beams-warped.png")
    var most = Tuning.defaults
    most.beamAttackMost = 32
    most.beamSustainRate = 6
    most.beamSustainLeast = 5
    most.beamSustainMost = 8
    let dense = try beamScene(after: 1, voice: 1, tuning: most)
    try renderStencil(dense, width: width, height: height).frame.dumpIfRequested(as: "beams-dense.png")
}
