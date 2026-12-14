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

/// The eye's coverage and brightness of every pixel of a target, worked out on the CPU from the
/// formulas alone, independently of the shader source: pixel centre to scene position to source
/// position, the distance read as `StoredField.distance` reads it, then the coverage of an N x N grid
/// of taps, with N = clamp(ceil(1 / s), 1, 4) and s drawable pixels per source pixel, and no early
/// out. The brightness, k, adds the glow worked out from the distance at the pixel's centre:
/// glow = strength * (0.45 exp(-d / (0.15 R)) + 0.55 exp(-d / R)), with d no less than 0 and R the
/// glow's radius in source pixels, and k = coverage + (1 - coverage) * glow. Neither has the shoulder
/// or the dither.
struct ReferenceCoverage {
    let width: Int
    let height: Int
    let values: [Double]
    let brightnessValues: [Double]

    /// The coverage of pixel (x, y).
    subscript(x: Int, y: Int) -> Double {
        values[y * width + x]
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
        let glowStrength = Double(uniforms.glowStrength)
        let glowRadius = Double(uniforms.glowRadius)

        /// The distance at drawable position (x, y): y down, top-left origin. Scalars rather than
        /// SIMD types, which are slow in a debug build.
        @Sendable func distance(pixelX: Double, pixelY: Double) -> Double {
            // Scene units: origin at the target's centre, y up.
            let sceneX = (pixelX - halfWidth) / pixelsPerUnit
            let sceneY = -(pixelY - halfHeight) / pixelsPerUnit
            // Source pixels: origin at the top-left corner, y down.
            let sourceX = centreX + sceneX / unitsPerSourcePixel
            let sourceY = centreY - sceneY / unitsPerSourcePixel
            return field.distance(x: sourceX, y: sourceY)
        }

        var values = [Double](repeating: 0, count: width * height)
        var brightnessValues = [Double](repeating: 0, count: width * height)
        values.withUnsafeMutableBufferPointer { values in
            brightnessValues.withUnsafeMutableBufferPointer { brightnessValues in
                // Each row writes only its own values, so the rows can run at once.
                nonisolated(unsafe) let values = values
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
                        if glowStrength > 0 {
                            let outside = max(distance(pixelX: Double(x) + 0.5, pixelY: Double(y) + 0.5), 0)
                            glow = glowStrength
                                * (0.45 * exp(-outside / (0.15 * glowRadius)) + 0.55 * exp(-outside / glowRadius))
                        }
                        values[y * width + x] = coverage
                        brightnessValues[y * width + x] = coverage + (1 - coverage) * glow
                    }
                }
            }
        }
        self.width = width
        self.height = height
        self.values = values
        self.brightnessValues = brightnessValues
    }
}
