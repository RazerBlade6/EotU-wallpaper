import EyeCore
import EyeRender
import Metal
import Testing

@Test func distanceFieldTextureHoldsTheField() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())

    // Inside left of an anti-aliased edge that moves right a little on each row, so every row
    // differs and the values run from about -15 to about 700, with fractional parts.
    let width = 720
    let height = 5
    var coverage = [UInt8](repeating: 0, count: width * height)
    for y in 0 ..< height {
        let edge = 15.1 + 0.2 * Double(y)
        for x in 0 ..< width {
            let covered = min(max(edge - Double(x), 0), 1)
            coverage[y * width + x] = UInt8((covered * 255).rounded())
        }
    }
    let field = DistanceField(mask: AlphaMask(width: width, height: height, coverage: coverage))
    let lowest = try #require(field.distances.min())
    let highest = try #require(field.distances.max())
    #expect(lowest < -14 && highest > 700)

    let texture = try DistanceFieldTexture.make(from: field, device: device)
    #expect(texture.pixelFormat == .r16Float)
    #expect(texture.width == width)
    #expect(texture.height == height)
    #expect(texture.mipmapLevelCount == 1)
    #expect(texture.usage == .shaderRead)
    #expect(texture.storageMode == .shared)

    var halves = [UInt16](repeating: 0, count: width * height)
    halves.withUnsafeMutableBytes { bytes in
        guard let base = bytes.baseAddress else { return }
        texture.getBytes(
            base,
            bytesPerRow: width * MemoryLayout<UInt16>.stride,
            from: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0
        )
    }
    // Half floats keep 11 significant bits, so the rounding error is at most |value| / 2048. The rows
    // differ, so a texture upside down would be out by far more than that near the edge.
    let wrong = (0 ..< width * height).filter { index in
        let value = field.distances[index]
        let read = Float(Float16(bitPattern: halves[index]))
        return abs(read - value) > abs(value) / 1024 + 1e-4
    }
    #expect(wrong.isEmpty)
}
