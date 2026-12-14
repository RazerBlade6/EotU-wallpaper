import EyeRender
import Foundation
import Metal
import Testing

// The same reference lives in Tests/EyeOfTheUniverseTests/ReferenceCoverage.swift: test targets
// cannot share code, so the two copies are kept identical.

/// A distance field as its texture stores it: the half floats read back from the texture and
/// widened, so a reference sees exactly the values the GPU filters.
struct StoredField {
    let width: Int
    let height: Int
    let values: [Float]

    init(_ texture: any MTLTexture) throws {
        try #require(texture.pixelFormat == .r16Float)
        try #require(texture.storageMode == .shared)
        let width = texture.width
        let height = texture.height
        var halves = [Float16](repeating: 0, count: width * height)
        halves.withUnsafeMutableBytes { buffer in
            texture.getBytes(
                buffer.baseAddress!,
                bytesPerRow: width * MemoryLayout<Float16>.stride,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }
        self.width = width
        self.height = height
        values = halves.map { Float($0) }
    }

    /// The field at source position (x, y), filtered as a GPU does it: bilinear, texel i's centre at
    /// i + 0.5, and texels beyond the border clamped to it.
    func sample(x: Double, y: Double) -> Double {
        let u = x - 0.5
        let v = y - 0.5
        let x0 = u.rounded(.down)
        let y0 = v.rounded(.down)
        let fx = u - x0
        let fy = v - y0
        func value(_ i: Int, _ j: Int) -> Double {
            Double(values[min(max(j, 0), height - 1) * width + min(max(i, 0), width - 1)])
        }
        let i = Int(x0)
        let j = Int(y0)
        let top = value(i, j) * (1 - fx) + value(i + 1, j) * fx
        let bottom = value(i, j + 1) * (1 - fx) + value(i + 1, j + 1) * fx
        return top * (1 - fy) + bottom * fy
    }

    /// The distance to the edge at source position (x, y), as the shader reads it: the field
    /// filtered at the position clamped to the outermost texel centres, plus how far the position
    /// lies beyond them.
    func distance(x: Double, y: Double) -> Double {
        let clampedX = min(max(x, 0.5), Double(width) - 0.5)
        let clampedY = min(max(y, 0.5), Double(height) - 0.5)
        let beyondX = x - clampedX
        let beyondY = y - clampedY
        return sample(x: clampedX, y: clampedY) + (beyondX * beyondX + beyondY * beyondY).squareRoot()
    }
}

/// The warp, as the formula has it, applied to a scene position p, with r = |p|. First the bulge, of
/// strength b and radius B, and the rings, up to four, each with a radius R_i and a strength A_i,
/// sharing a width w:
/// bulged = r / (1 + b exp(-(r / B)^2)), or r without a bulge,
/// radial = bulged - sum over the rings with A_i > 0 of A_i exp(-((r - R_i) / w)^2),
/// p' = p max(radial, 0) / r, or p itself when r is 0, and none of this without a bulge or a ring
/// strength.
/// Then the wobble's three layers of transverse waves, also evaluated at p, added to p':
/// q = p' + strength * sum over i of share_i n_i sin(2 pi frequency_i k_i . p + phase_i),
/// with k_i = (cos angle_i, sin angle_i) and n_i = (-sin angle_i, cos angle_i), and the layers'
/// angles 25, 140 and 265 degrees, frequencies 0.9, 1.7 and 2.9 cycles per scene unit and shares
/// 0.5, 0.3 and 0.2. Worked out in `Double`. Without any strength it is the identity.
struct ReferenceWarp: Sendable {
    private struct Layer: Sendable {
        let kx: Double
        let ky: Double
        /// 2 pi times the frequency.
        let wavenumber: Double
        /// The share times the strength.
        let amplitude: Double
        let phase: Double

        init(degrees: Double, frequency: Double, share: Double, strength: Double, phase: Double) {
            let angle = degrees * .pi / 180
            kx = cos(angle)
            ky = sin(angle)
            wavenumber = 2 * .pi * frequency
            amplitude = share * strength
            self.phase = phase
        }

        /// Adds the layer's displacement at (x, y) to (qx, qy): along n = (-ky, kx).
        func add(x: Double, y: Double, to qx: inout Double, _ qy: inout Double) {
            let wave = amplitude * sin(wavenumber * (kx * x + ky * y) + phase)
            qx -= ky * wave
            qy += kx * wave
        }
    }

    private struct Ring: Sendable {
        let radius: Double
        let strength: Double

        /// The ring's push at distance r from the centre, for a width w.
        func push(r: Double, width: Double) -> Double {
            guard strength > 0 else { return 0 }
            let x = (r - radius) / width
            return strength * exp(-x * x)
        }
    }

    let strength: Double
    // Three layers and four rings in tuples rather than arrays, which are slow in a debug build.
    private let layers: (Layer, Layer, Layer)
    private let rings: (Ring, Ring, Ring, Ring)
    private let ringWidth: Double
    private let hasRings: Bool
    private let bulge: Double
    private let bulgeRadius: Double

    /// The warp the uniforms ask for: a wobble of `wobbleStrength` scene units at the three phases,
    /// in radians, the four rings and the bulge.
    init(uniforms: SceneUniforms) {
        let phases = uniforms.wobblePhases
        let strength = Double(uniforms.wobbleStrength)
        self.strength = strength
        layers = (
            Layer(degrees: 25, frequency: 0.9, share: 0.5, strength: strength, phase: Double(phases.x)),
            Layer(degrees: 140, frequency: 1.7, share: 0.3, strength: strength, phase: Double(phases.y)),
            Layer(degrees: 265, frequency: 2.9, share: 0.2, strength: strength, phase: Double(phases.z))
        )
        let radii = uniforms.ringRadii
        let strengths = uniforms.ringStrengths
        rings = (
            Ring(radius: Double(radii.x), strength: Double(strengths.x)),
            Ring(radius: Double(radii.y), strength: Double(strengths.y)),
            Ring(radius: Double(radii.z), strength: Double(strengths.z)),
            Ring(radius: Double(radii.w), strength: Double(strengths.w))
        )
        ringWidth = Double(uniforms.ringWidth)
        hasRings = (0 ..< 4).contains { strengths[$0] > 0 }
        bulge = Double(uniforms.bulge)
        bulgeRadius = Double(uniforms.bulgeRadius)
    }

    /// The scene position at which the eye is read for scene position (x, y).
    func callAsFunction(x: Double, y: Double) -> (x: Double, y: Double) {
        var qx = x
        var qy = y
        if hasRings || bulge > 0 {
            let r = (x * x + y * y).squareRoot()
            var radial = r
            if bulge > 0 {
                let u = r / bulgeRadius
                radial = r / (1 + bulge * exp(-u * u))
            }
            if hasRings {
                radial -= rings.0.push(r: r, width: ringWidth) + rings.1.push(r: r, width: ringWidth)
                    + rings.2.push(r: r, width: ringWidth) + rings.3.push(r: r, width: ringWidth)
            }
            if r > 0 {
                let scale = max(radial, 0) / r
                qx = x * scale
                qy = y * scale
            }
        }
        if strength > 0 {
            layers.0.add(x: x, y: y, to: &qx, &qy)
            layers.1.add(x: x, y: y, to: &qx, &qy)
            layers.2.add(x: x, y: y, to: &qx, &qy)
        }
        return (qx, qy)
    }
}

/// The eye's coverage and brightness of every pixel of a target, worked out on the CPU from the
/// formulas alone, independently of the shader source: pixel centre to scene position, through
/// `ReferenceWarp`, to source position, the distance read as `StoredField.distance` reads it, then the
/// coverage of an N x N grid of taps, each warped on its own, with N = clamp(ceil(1 / s), 1, 4) and s
/// drawable pixels per source pixel, and no early out.
///
/// The glow's level, G, is worked out from the distance at the pixel centre's warped position, d, no
/// less than 0, and that warped position's distance from the eye's centre, r, both in source pixels:
/// halo = haloStrength exp(-d / haloRadius),
/// haze = hazeStrength (1 - exp(-d / hazeOnset)) exp(-d / hazeRadius) exp(-max(r - rimRadius, 0) / hazeReach),
/// without the second factor when there is no onset,
/// mask = smoothstep(holeRadius, 1.25 holeRadius, r), or 1 without a hole, and
/// G = (halo + haze) mask. The brightness, k, as a fraction of the eye's in the blue channel, is
/// coverage + (1 - coverage) G glowBlue / colourBlue, with both blues in linear light. None of them
/// has the shoulder or the dither.
struct ReferenceCoverage {
    let width: Int
    let height: Int
    let values: [Double]
    let glowValues: [Double]
    let brightnessValues: [Double]

    /// The coverage of pixel (x, y).
    subscript(x: Int, y: Int) -> Double {
        values[y * width + x]
    }

    /// The glow's level at pixel (x, y), G, as a multiple of the glow colour.
    func glow(x: Int, y: Int) -> Double {
        glowValues[y * width + x]
    }

    /// The brightness of pixel (x, y), k, as a fraction of the eye's.
    func brightness(x: Int, y: Int) -> Double {
        brightnessValues[y * width + x]
    }

    init(field: StoredField, uniforms: SceneUniforms) {
        let width = Int(uniforms.resolution.x)
        let height = Int(uniforms.resolution.y)
        let halfWidth = 0.5 * Double(uniforms.resolution.x)
        let halfHeight = 0.5 * Double(uniforms.resolution.y)
        let centreX = Double(uniforms.artCentre.x)
        let centreY = Double(uniforms.artCentre.y)
        let pixelsPerUnit = Double(uniforms.pixelsPerUnit)
        let unitsPerSourcePixel = Double(uniforms.unitsPerSourcePixel)
        let s = pixelsPerUnit * unitsPerSourcePixel
        let n = min(max(Int((1 / s).rounded(.up)), 1), 4)
        let haloStrength = Double(uniforms.haloStrength)
        let haloRadius = Double(uniforms.haloRadius)
        let hazeStrength = Double(uniforms.hazeStrength)
        let hazeRadius = Double(uniforms.hazeRadius)
        let hazeReach = Double(uniforms.hazeReach)
        let hazeOnset = Double(uniforms.hazeOnset)
        let rimRadius = Double(uniforms.rimRadius)
        let holeRadius = Double(uniforms.holeRadius)
        let glowToColour = Double(uniforms.glowColour.z) / Double(uniforms.colour.z)
        let warp = ReferenceWarp(uniforms: uniforms)

        /// The source position the eye is read at for drawable position (x, y): y down, top-left
        /// origin. Scalars rather than SIMD types, which are slow in a debug build.
        @Sendable func source(pixelX: Double, pixelY: Double) -> (x: Double, y: Double) {
            // Scene units: origin at the target's centre, y up.
            let scene = warp(x: (pixelX - halfWidth) / pixelsPerUnit, y: -(pixelY - halfHeight) / pixelsPerUnit)
            // Source pixels: origin at the top-left corner, y down.
            return (centreX + scene.x / unitsPerSourcePixel, centreY - scene.y / unitsPerSourcePixel)
        }

        /// The distance at drawable position (x, y).
        @Sendable func distance(pixelX: Double, pixelY: Double) -> Double {
            let position = source(pixelX: pixelX, pixelY: pixelY)
            return field.distance(x: position.x, y: position.y)
        }

        @Sendable func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
            let t = min(max((x - a) / (b - a), 0), 1)
            return t * t * (3 - 2 * t)
        }

        var values = [Double](repeating: 0, count: width * height)
        var glowValues = [Double](repeating: 0, count: width * height)
        var brightnessValues = [Double](repeating: 0, count: width * height)
        values.withUnsafeMutableBufferPointer { values in
            glowValues.withUnsafeMutableBufferPointer { glowValues in
                brightnessValues.withUnsafeMutableBufferPointer { brightnessValues in
                    // Each row writes only its own values, so the rows can run at once.
                    nonisolated(unsafe) let values = values
                    nonisolated(unsafe) let glowValues = glowValues
                    nonisolated(unsafe) let brightnessValues = brightnessValues
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        for x in 0 ..< width {
                            var total = 0.0
                            for j in 0 ..< n {
                                for i in 0 ..< n {
                                    let d = distance(
                                        pixelX: Double(x) + 0.5 + (Double(i) + 0.5) / Double(n) - 0.5,
                                        pixelY: Double(y) + 0.5 + (Double(j) + 0.5) / Double(n) - 0.5
                                    )
                                    total += min(max(0.5 - d * s * Double(n), 0), 1)
                                }
                            }
                            let coverage = total / Double(n * n)
                            var glow = 0.0
                            if haloStrength > 0 || hazeStrength > 0 {
                                let position = source(pixelX: Double(x) + 0.5, pixelY: Double(y) + 0.5)
                                let outside = max(field.distance(x: position.x, y: position.y), 0)
                                let dx = position.x - centreX
                                let dy = position.y - centreY
                                let r = (dx * dx + dy * dy).squareRoot()
                                let halo = haloStrength * exp(-outside / haloRadius)
                                let rise = hazeOnset > 0 ? 1 - exp(-outside / hazeOnset) : 1
                                let haze = hazeStrength * rise * exp(-outside / hazeRadius)
                                    * exp(-max(r - rimRadius, 0) / hazeReach)
                                let mask = holeRadius > 0 ? smoothstep(holeRadius, 1.25 * holeRadius, r) : 1
                                glow = (halo + haze) * mask
                            }
                            values[y * width + x] = coverage
                            glowValues[y * width + x] = glow
                            brightnessValues[y * width + x] = coverage + (1 - coverage) * glow * glowToColour
                        }
                    }
                }
            }
        }
        self.width = width
        self.height = height
        self.values = values
        self.glowValues = glowValues
        self.brightnessValues = brightnessValues
    }
}
