import EyeCore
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

/// A half-resolution texture as the reference works it out, one value per half-resolution pixel, in
/// `Double`: the light pass's or the ray pass's, without the 16-bit float storage.
struct HalfResolution: Sendable {
    let width: Int
    let height: Int
    let values: [Double]

    /// The texture read at drawable position (x, y), as a GPU filters it: half-resolution texel i's
    /// centre at i + 0.5 stands for drawable position 2 i + 1, bilinear between texel centres, and
    /// texels beyond the border clamped to it.
    func sample(x: Double, y: Double) -> Double {
        let u = 0.5 * x - 0.5
        let v = 0.5 * y - 0.5
        let x0 = u.rounded(.down)
        let y0 = v.rounded(.down)
        let fx = u - x0
        let fy = v - y0
        let i = Int(x0)
        let j = Int(y0)
        let left = min(max(i, 0), width - 1)
        let right = min(max(i + 1, 0), width - 1)
        let top = min(max(j, 0), height - 1)
        let bottom = min(max(j + 1, 0), height - 1)
        let upper = values[top * width + left] * (1 - fx) + values[top * width + right] * fx
        let lower = values[bottom * width + left] * (1 - fx) + values[bottom * width + right] * fx
        return upper * (1 - fy) + lower * fy
    }
}

/// The lowbias32 integer hash, as `Scene.metal` has it, with the same wrapping arithmetic.
func referenceLowbias32(_ value: UInt32) -> UInt32 {
    var x = value
    x ^= x >> 16
    x = x &* 0x7feb_352d
    x ^= x >> 15
    x = x &* 0x846c_a68b
    x ^= x >> 16
    return x
}

/// The noise of a pixel's integer coordinates, in [0, 1), as `dither_noise` in `Scene.metal` has it:
/// the hash's top 24 bits, which a float holds exactly.
func referenceNoise(x: UInt32, y: UInt32) -> Float {
    Float(referenceLowbias32(x &+ referenceLowbias32(y)) >> 8) * (1.0 / 16_777_216.0)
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
/// G = (halo + haze) mask.
///
/// With rays (a ray strength and a ray length above 0), the light pass at every half-resolution pixel,
/// whose drawable position P is twice its own, with q the warped position P reads the eye at, d the
/// distance there, r q's distance from the eye's centre, both in source pixels, and s as above:
/// cover = clamp(0.5 - d s / 2, 0, 1),
/// core = exp(-(r / (0.75 rimRadius))^2) mask, or 0 when rimRadius is 0 or less, and
/// L = core (1 - cover) + 0.5 cover.
/// Then the ray pass at every half-resolution pixel, with C the target's centre, v = P - C and
/// r = |v| / pixelsPerUnit in scene units, and the jitter the noise of the half-resolution pixel's
/// integer coordinates:
/// R = (2 / 32) sum over k = 0 ..< 32 of L(C + v (1 - l_k / r)) (1 - l_k / rayLength),
/// l_k = (k + jitter) / 32 rayLength, stopping at the first l_k at or beyond r, and R = 0 when r is 0.
/// r and l_k are worked out in `Float` as the shader does, so that the two stop at the same step; the
/// rest is in `Double`. With a shimmer (a shimmer depth D above 0), R is then scaled by
/// 1 + D (0.6 sin(5 theta + phase) + 0.4 sin(8 theta - 2 phase)), with theta = atan2(-v.y, v.x), P's
/// angle about C anticlockwise from +x with y up, and phase the shimmer's. L and R are read
/// bilinearly, clamped to the edge, as `HalfResolution` reads them. Each pixel's rays, from the pixel
/// centre's d and r as the glow takes them, are
/// rays = rayStrength R(pixel centre) mask (1 - exp(-d / rayOnset)),
/// without the last factor when there is no onset, and 0 without rays.
///
/// With sparks (a spark strength above 0, which the uniforms carry only when the scene has sparks),
/// the first 4096 of `sparks` are summed at every pixel centre P. With C the target's centre and
/// ppu the pixels per unit, a spark with head h, tail t, size z and brightness b has, in pixels, y down,
/// H = C + (h.x, -h.y) ppu, T = C + (t.x, -t.y) ppu, sigma = max(z ppu, 0.8),
/// B = b min(z ppu / sigma, 1), or 0 when z is 0 or less, and
/// level(P) = B max(exp(-(d / sigma)^2) - exp(-9), 0) / (1 - exp(-9)), d the distance from P to the
/// segment T-H, and S(P) is the sum of the levels. Each pixel's sparks, with the mask of the pixel
/// centre's r as the glow takes it, are
/// sparks = sparkStrength S(pixel centre) mask, and 0 without sparks.
///
/// The composite, in linear light, is colour coverage + (1 - coverage) glowColour (G + rays + sparks)
/// per channel, then the shoulder: where the largest channel m is above 0.8, every channel is scaled by
/// (0.8 + 0.2 (1 - exp(-(m - 0.8) / 0.2))) / m. The brightness, k, as a fraction of the eye's in the
/// blue channel, is the composite's blue over the colour's own, both in linear light. Below the
/// shoulder's knee that is coverage + (1 - coverage) (G + rays + sparks) glowBlue / colourBlue. None of
/// them has the dither.
struct ReferenceCoverage {
    let width: Int
    let height: Int
    let values: [Double]
    let glowValues: [Double]
    let rayValues: [Double]
    let sparkValues: [Double]
    let brightnessValues: [Double]

    /// The coverage of pixel (x, y).
    subscript(x: Int, y: Int) -> Double {
        values[y * width + x]
    }

    /// The glow's level at pixel (x, y), G, as a multiple of the glow colour.
    func glow(x: Int, y: Int) -> Double {
        glowValues[y * width + x]
    }

    /// The rays' level at pixel (x, y), as a multiple of the glow colour.
    func rays(x: Int, y: Int) -> Double {
        rayValues[y * width + x]
    }

    /// The sparks' level at pixel (x, y), as a multiple of the glow colour.
    func sparks(x: Int, y: Int) -> Double {
        sparkValues[y * width + x]
    }

    /// The brightness of pixel (x, y), k, as a fraction of the eye's.
    func brightness(x: Int, y: Int) -> Double {
        brightnessValues[y * width + x]
    }

    /// The reference for `uniforms`, which the scene's `sparks` are drawn with when it carries a spark
    /// strength.
    init(field: StoredField, uniforms: SceneUniforms, sparks: [Spark] = []) {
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
        let rayStrength = Double(uniforms.rayStrength)
        let rayOnset = Double(uniforms.rayOnset)
        let hasRays = uniforms.rayStrength > 0 && uniforms.rayLength > 0
        let sparkStrength = Double(uniforms.sparkStrength)
        let colour = (Double(uniforms.colour.x), Double(uniforms.colour.y), Double(uniforms.colour.z))
        let glowColour = (Double(uniforms.glowColour.x), Double(uniforms.glowColour.y), Double(uniforms.glowColour.z))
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

        @Sendable func mask(_ r: Double) -> Double {
            holeRadius > 0 ? smoothstep(holeRadius, 1.25 * holeRadius, r) : 1
        }

        // The two half-resolution passes, when there are rays.
        let rayTexture: HalfResolution? = hasRays ? {
            let halfWidth = (width + 1) / 2
            let halfHeight = (height + 1) / 2
            let light = HalfResolution(
                width: halfWidth,
                height: halfHeight,
                values: Self.perPixel(width: halfWidth, height: halfHeight) { i, j in
                    let position = source(pixelX: Double(2 * i + 1), pixelY: Double(2 * j + 1))
                    let d = field.distance(x: position.x, y: position.y)
                    let cover = min(max(0.5 - d * s * 0.5, 0), 1)
                    var core = 0.0
                    if rimRadius > 0 {
                        let dx = position.x - centreX
                        let dy = position.y - centreY
                        let r = (dx * dx + dy * dy).squareRoot()
                        let u = r / (0.75 * rimRadius)
                        core = exp(-u * u) * mask(r)
                    }
                    return core * (1 - cover) + 0.5 * cover
                }
            )
            let rayLength = uniforms.rayLength
            let pixelsPerUnitFloat = uniforms.pixelsPerUnit
            let centre = 0.5 * uniforms.resolution
            let hasShimmer = uniforms.rayShimmer > 0
            let shimmer = Double(uniforms.rayShimmer)
            let shimmerPhase = Double(uniforms.rayShimmerPhase)
            return HalfResolution(
                width: halfWidth,
                height: halfHeight,
                values: Self.perPixel(width: halfWidth, height: halfHeight) { i, j in
                    // In Float, as the shader works them out, so that both stop at the same step.
                    let vx = Float(2 * i + 1) - centre.x
                    let vy = Float(2 * j + 1) - centre.y
                    let r = (vx * vx + vy * vy).squareRoot() / pixelsPerUnitFloat
                    guard r > 0 else { return 0 }
                    let jitter = referenceNoise(x: UInt32(i), y: UInt32(j))
                    var total = 0.0
                    for k in 0 ..< 32 {
                        let l = (Float(k) + jitter) / 32 * rayLength
                        if l >= r { break }
                        let along = 1 - Double(l) / Double(r)
                        let lit = light.sample(
                            x: Double(centre.x) + Double(vx) * along,
                            y: Double(centre.y) + Double(vy) * along
                        )
                        total += lit * (1 - Double(l) / Double(rayLength))
                    }
                    let gathered = total * (2.0 / 32)
                    guard hasShimmer else { return gathered }
                    let theta = atan2(-Double(vy), Double(vx))
                    let waves = 0.6 * sin(5 * theta + shimmerPhase) + 0.4 * sin(8 * theta - 2 * shimmerPhase)
                    return gathered * (1 + shimmer * waves)
                }
            )
        }() : nil

        // The sparks' S at every pixel centre, each spark added over the pixels whose centres lie
        // within 3 sigma of its segment, beyond which its level is 0.
        let sparkLevels: [Double]? = sparkStrength > 0 && !sparks.isEmpty ? Self.sparkLevels(
            sparks.prefix(4096), width: width, height: height, pixelsPerUnit: pixelsPerUnit
        ) : nil

        var values = [Double](repeating: 0, count: width * height)
        var glowValues = [Double](repeating: 0, count: width * height)
        var rayValues = [Double](repeating: 0, count: width * height)
        var sparkValues = [Double](repeating: 0, count: width * height)
        var brightnessValues = [Double](repeating: 0, count: width * height)
        values.withUnsafeMutableBufferPointer { values in
            glowValues.withUnsafeMutableBufferPointer { glowValues in
                rayValues.withUnsafeMutableBufferPointer { rayValues in
                    sparkValues.withUnsafeMutableBufferPointer { sparkValues in
                        brightnessValues.withUnsafeMutableBufferPointer { brightnessValues in
                            // Each row writes only its own values, so the rows can run at once.
                            nonisolated(unsafe) let values = values
                            nonisolated(unsafe) let glowValues = glowValues
                            nonisolated(unsafe) let rayValues = rayValues
                            nonisolated(unsafe) let sparkValues = sparkValues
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
                                    var rays = 0.0
                                    var sparkLight = 0.0
                                    if haloStrength > 0 || hazeStrength > 0 || rayTexture != nil || sparkLevels != nil {
                                        let position = source(pixelX: Double(x) + 0.5, pixelY: Double(y) + 0.5)
                                        let outside = max(field.distance(x: position.x, y: position.y), 0)
                                        let dx = position.x - centreX
                                        let dy = position.y - centreY
                                        let r = (dx * dx + dy * dy).squareRoot()
                                        if haloStrength > 0 || hazeStrength > 0 {
                                            let halo = haloStrength * exp(-outside / haloRadius)
                                            let rise = hazeOnset > 0 ? 1 - exp(-outside / hazeOnset) : 1
                                            let haze = hazeStrength * rise * exp(-outside / hazeRadius)
                                                * exp(-max(r - rimRadius, 0) / hazeReach)
                                            glow = (halo + haze) * mask(r)
                                        }
                                        if let rayTexture {
                                            let gathered = rayTexture.sample(x: Double(x) + 0.5, y: Double(y) + 0.5)
                                            let rise = rayOnset > 0 ? 1 - exp(-outside / rayOnset) : 1
                                            rays = rayStrength * gathered * mask(r) * rise
                                        }
                                        if let sparkLevels {
                                            sparkLight = sparkStrength * sparkLevels[y * width + x] * mask(r)
                                        }
                                    }
                                    values[y * width + x] = coverage
                                    glowValues[y * width + x] = glow
                                    rayValues[y * width + x] = rays
                                    sparkValues[y * width + x] = sparkLight
                                    // The composite in linear light, then the shoulder on its largest channel.
                                    let light = glow + rays + sparkLight
                                    let red = colour.0 * coverage + (1 - coverage) * glowColour.0 * light
                                    let green = colour.1 * coverage + (1 - coverage) * glowColour.1 * light
                                    var blue = colour.2 * coverage + (1 - coverage) * glowColour.2 * light
                                    let largest = max(red, green, blue)
                                    if largest > 0.8 {
                                        blue *= (0.8 + 0.2 * (1 - exp(-(largest - 0.8) / 0.2))) / largest
                                    }
                                    brightnessValues[y * width + x] = blue / colour.2
                                }
                            }
                        }
                    }
                }
            }
        }
        self.width = width
        self.height = height
        self.values = values
        self.glowValues = glowValues
        self.rayValues = rayValues
        self.sparkValues = sparkValues
        self.brightnessValues = brightnessValues
    }

    /// S, the sparks' summed level, at the centre of every pixel of a `width` x `height` target with
    /// `pixelsPerUnit` pixels per scene unit, as the type's description has it.
    private static func sparkLevels(
        _ sparks: ArraySlice<Spark>,
        width: Int,
        height: Int,
        pixelsPerUnit: Double
    ) -> [Double] {
        let edge = exp(-9.0)
        var levels = [Double](repeating: 0, count: width * height)
        for spark in sparks {
            let size = Double(spark.size)
            guard size > 0 else { continue }
            let sigma = max(size * pixelsPerUnit, 0.8)
            let brightness = Double(spark.brightness) * min(size * pixelsPerUnit / sigma, 1)
            let headX = 0.5 * Double(width) + Double(spark.head.x) * pixelsPerUnit
            let headY = 0.5 * Double(height) - Double(spark.head.y) * pixelsPerUnit
            let tailX = 0.5 * Double(width) + Double(spark.tail.x) * pixelsPerUnit
            let tailY = 0.5 * Double(height) - Double(spark.tail.y) * pixelsPerUnit
            let segmentX = headX - tailX
            let segmentY = headY - tailY
            let lengthSquared = segmentX * segmentX + segmentY * segmentY
            let reach = 3 * sigma
            let left = max(Int((min(headX, tailX) - reach).rounded(.down)), 0)
            let right = min(Int((max(headX, tailX) + reach).rounded(.up)), width - 1)
            let top = max(Int((min(headY, tailY) - reach).rounded(.down)), 0)
            let bottom = min(Int((max(headY, tailY) + reach).rounded(.up)), height - 1)
            guard left <= right, top <= bottom else { continue }
            for y in top ... bottom {
                for x in left ... right {
                    let px = Double(x) + 0.5 - tailX
                    let py = Double(y) + 0.5 - tailY
                    let t = lengthSquared > 0 ? min(max((px * segmentX + py * segmentY) / lengthSquared, 0), 1) : 0
                    let dx = px - t * segmentX
                    let dy = py - t * segmentY
                    let u = (dx * dx + dy * dy).squareRoot() / sigma
                    levels[y * width + x] += brightness * max(exp(-u * u) - edge, 0) / (1 - edge)
                }
            }
        }
        return levels
    }

    /// `value` at every pixel of a `width` x `height` grid, row by row, the rows worked out at once.
    private static func perPixel(
        width: Int,
        height: Int,
        _ value: @Sendable (_ x: Int, _ y: Int) -> Double
    ) -> [Double] {
        var values = [Double](repeating: 0, count: width * height)
        values.withUnsafeMutableBufferPointer { values in
            // Each row writes only its own values.
            nonisolated(unsafe) let values = values
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for x in 0 ..< width {
                    values[y * width + x] = value(x, y)
                }
            }
        }
        return values
    }
}
