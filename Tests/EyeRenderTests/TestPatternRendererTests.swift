import EyeRender
import Metal
import Testing

// Even sizes, so that every pixel has an exact mirror image across both centre lines.
private let width = 128
private let height = 96

/// One rendered frame in `.bgr10a2Unorm`, read back as 10-bit channel values.
private struct Frame: Equatable {
    let pixels: [UInt32]

    struct Pixel {
        let red: Int
        let green: Int
        let blue: Int
        let alpha: Int
    }

    // bgr10a2Unorm packs blue in bits 0-9, green in 10-19, red in 20-29 and alpha in 30-31.
    subscript(x: Int, y: Int) -> Pixel {
        let value = pixels[y * width + x]
        return Pixel(
            red: Int((value >> 20) & 0x3ff),
            green: Int((value >> 10) & 0x3ff),
            blue: Int(value & 0x3ff),
            alpha: Int(value >> 30)
        )
    }
}

@MainActor
private func render(_ renderer: TestPatternRenderer, time: Double) throws -> Frame {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgr10a2Unorm, width: width, height: height, mipmapped: false
    )
    descriptor.usage = .renderTarget
    descriptor.storageMode = .shared
    let texture = try #require(renderer.device.makeTexture(descriptor: descriptor))

    let commandBuffer = try renderer.encodeFrame(time: time, into: texture)
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    #expect(commandBuffer.status == .completed)
    #expect(commandBuffer.error == nil)

    var pixels = [UInt32](repeating: 0, count: width * height)
    pixels.withUnsafeMutableBytes { buffer in
        texture.getBytes(
            buffer.baseAddress!,
            bytesPerRow: width * 4,
            from: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0
        )
    }
    return Frame(pixels: pixels)
}

@MainActor
private func makeRenderer() throws -> TestPatternRenderer {
    let device = try #require(MTLCreateSystemDefaultDevice())
    return try TestPatternRenderer(device: device)
}

@MainActor
@Test func pipelineBuildsForTheDrawableFormat() throws {
    let renderer = try makeRenderer()
    let pipeline = try renderer.preparePipeline(for: .bgr10a2Unorm)
    // Cached: the same state comes back.
    #expect(try renderer.preparePipeline(for: .bgr10a2Unorm) === pipeline)
}

@MainActor
@Test func rendererAcceptsAnAlreadyCompiledLibrary() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let library = try ShaderLibrary.makeLibrary(device: device)
    let renderer = try TestPatternRenderer(device: device, library: library)
    try renderer.preparePipeline(for: .bgr10a2Unorm)
    try renderer.preparePipeline(for: .rgba8Unorm)
}

@Test func uniformLayoutMatchesTheShader() throws {
    #expect(MemoryLayout<TestPatternUniforms>.size == 16)
    #expect(MemoryLayout<TestPatternUniforms>.stride == 16)
    #expect(MemoryLayout<TestPatternUniforms>.offset(of: \.time) == 0)
    #expect(MemoryLayout<TestPatternUniforms>.offset(of: \.resolution) == 8)

    // Ask Metal for the shader's own layout of the struct.
    let device = try #require(MTLCreateSystemDefaultDevice())
    let library = try ShaderLibrary.makeLibrary(device: device)
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: TestPatternRenderer.vertexFunctionName)
    descriptor.fragmentFunction = library.makeFunction(name: TestPatternRenderer.fragmentFunctionName)
    descriptor.colorAttachments[0].pixelFormat = .bgr10a2Unorm
    let (_, reflection) = try device.makeRenderPipelineState(
        descriptor: descriptor, options: [.bindingInfo, .bufferTypeInfo]
    )
    let binding = try #require(
        reflection?.fragmentBindings.compactMap { $0 as? any MTLBufferBinding }.first { $0.index == 0 }
    )
    #expect(binding.bufferDataSize == MemoryLayout<TestPatternUniforms>.size)
    let members = try #require(binding.bufferStructType?.members)
    let offsets = Dictionary(uniqueKeysWithValues: members.map { ($0.name, $0.offset) })
    #expect(offsets == ["time": 0, "resolution": 8])
}

@Test func timeIsWrappedToTheOrbitPeriod() {
    let period = TestPatternRenderer.orbitPeriod
    #expect(TestPatternRenderer.uniforms(time: 1, width: 4, height: 2) ==
        TestPatternUniforms(time: 1, resolution: SIMD2(4, 2)))
    // A week in, the uniform still holds the phase to well under a frame.
    let week = 7 * 24 * 3600.0
    let wrapped = TestPatternRenderer.uniforms(time: week + 1.5, width: 1, height: 1).time
    #expect(abs(wrapped - 1.5) < 1e-6)
    let negative = TestPatternRenderer.uniforms(time: -1, width: 1, height: 1).time
    #expect(abs(Double(negative) - (period - 1)) < 1e-6)
}

@MainActor
@Test func centreIsVioletAndCornersAreBlack() throws {
    let renderer = try makeRenderer()
    let frame = try render(renderer, time: 0)

    // Left of the centre, on the undithered half, away from the dot.
    let centre = frame[width / 2 - 1, height / 2 - 1]
    #expect(centre.blue > centre.red)
    #expect(centre.red > centre.green)
    // The peak is roughly a quarter to a third of full scale (0.3 x 1023 is about 307).
    #expect(centre.blue > 256 && centre.blue < 341)
    #expect(centre.alpha == 3)

    // The corners lie beyond the glow's reach; at most the dither's 1 LSB is left.
    for (x, y) in [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)] {
        let corner = frame[x, y]
        #expect(max(corner.red, corner.green, corner.blue) <= 1, "corner (\(x), \(y))")
        #expect(corner.alpha == 3)
    }
}

@MainActor
@Test func sameTimeRendersTheSameImage() throws {
    let renderer = try makeRenderer()
    #expect(try render(renderer, time: 1.25) == render(renderer, time: 1.25))
}

@MainActor
@Test func dotOrbitsOverTime() throws {
    let renderer = try makeRenderer()
    let start = try render(renderer, time: 0)
    let quarter = try render(renderer, time: 1)
    #expect(start != quarter)

    // At time 0 the dot sits at radius 0.5 to the right of the centre (0.5 x 48 = 24 pixels);
    // a quarter turn later, a second on, it is above the centre.
    let right = (x: width / 2 + 24, y: height / 2)
    let top = (x: width / 2, y: height / 2 - 24)
    #expect(start[right.x, right.y].blue > 900)
    #expect(quarter[right.x, right.y].blue < 400)
    #expect(quarter[top.x, top.y].blue > 900)
    #expect(start[top.x, top.y].blue < 400)
}

@MainActor
@Test func onlyTheRightHalfIsDithered() throws {
    let renderer = try makeRenderer()
    // At time 0 the dot is on the centre row of the right half, so the left half is free of it.
    let frame = try render(renderer, time: 0)

    // Undithered: the left half is exactly symmetric top to bottom.
    for y in 0..<(height / 2) {
        for x in 0..<(width / 2) {
            let upper = frame[x, y]
            let lower = frame[x, height - 1 - y]
            #expect(upper.red == lower.red && upper.green == lower.green && upper.blue == lower.blue)
        }
    }

    // Dithered: right-half pixels differ from their left mirror image, by at most 1 LSB
    // (noise of under 1 LSB moves a rounded value by at most one step). Rows near the dot are skipped.
    var samples = 0
    var differing = 0
    for y in 0..<height where abs(y - height / 2) > 4 {
        for x in (width / 2)..<width {
            let dithered = frame[x, y]
            let plain = frame[width - 1 - x, y]
            for (a, b) in [(dithered.red, plain.red), (dithered.green, plain.green), (dithered.blue, plain.blue)] {
                #expect(abs(a - b) <= 1)
                samples += 1
                if a != b { differing += 1 }
            }
        }
    }
    // Uniform noise over [-1, 1) LSB changes the rounded value for about half the samples inside
    // the glow, and a quarter on black, where negative noise is clipped; a tenth is a loose floor
    // that still proves the dither is there.
    #expect(differing > samples / 10)
}
