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
}

/// The eye's coverage of every pixel of a target, worked out on the CPU from the formulas alone,
/// independently of the shader source: pixel centre to scene position to source position, the
/// field filtered as `StoredField` does it, then the coverage of an N x N grid of taps, with
/// N = clamp(ceil(1 / s), 1, 4) and s drawable pixels per source pixel, and no early out.
struct ReferenceCoverage {
    let width: Int
    let height: Int
    let values: [Double]

    subscript(x: Int, y: Int) -> Double {
        values[y * width + x]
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

        var values = [Double](repeating: 0, count: width * height)
        values.withUnsafeMutableBufferPointer { values in
            // Each row writes only its own values, so the rows can run at once.
            nonisolated(unsafe) let values = values
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for x in 0 ..< width {
                    var total = 0.0
                    for j in 0 ..< n {
                        for i in 0 ..< n {
                            // The tap, in drawable pixels: y down, top-left origin. Scalars rather
                            // than SIMD types, which are slow in a debug build.
                            let pixelX = Double(x) + 0.5 + (Double(i) + 0.5) / Double(n) - 0.5
                            let pixelY = Double(y) + 0.5 + (Double(j) + 0.5) / Double(n) - 0.5
                            // Scene units: origin at the target's centre, y up.
                            let sceneX = (pixelX - halfWidth) / pixelsPerUnit
                            let sceneY = -(pixelY - halfHeight) / pixelsPerUnit
                            // Source pixels: origin at the top-left corner, y down.
                            let sourceX = centreX + sceneX / unitsPerSourcePixel
                            let sourceY = centreY - sceneY / unitsPerSourcePixel
                            let d = field.sample(x: sourceX, y: sourceY)
                            total += min(max(0.5 - d * s * Double(n), 0), 1)
                        }
                    }
                    values[y * width + x] = total / Double(n * n)
                }
            }
        }
        self.width = width
        self.height = height
        self.values = values
    }
}
