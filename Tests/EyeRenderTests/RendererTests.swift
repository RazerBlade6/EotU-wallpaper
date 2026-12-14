import EyeCore
import EyeRender
import Metal
import Testing

// MARK: - Offscreen rendering

/// One rendered frame in `.bgr10a2Unorm`, read back as 10-bit channel values.
private struct Frame: Equatable {
    let width: Int
    let height: Int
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

extension Frame.Pixel {
    /// Opaque, with every channel of `colour` as a 10-bit target stores it, to within one step.
    func has(_ colour: SIMD3<Float>) -> Bool {
        func expected(_ channel: Float) -> Int { Int((channel * 1023).rounded()) }
        return abs(red - expected(colour.x)) <= 1
            && abs(green - expected(colour.y)) <= 1
            && abs(blue - expected(colour.z)) <= 1
            && alpha == 3
    }

    var isBlack: Bool {
        red == 0 && green == 0 && blue == 0 && alpha == 3
    }
}

@MainActor
private func render(_ renderer: Renderer, scene: SceneState, width: Int, height: Int) throws -> Frame {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgr10a2Unorm, width: width, height: height, mipmapped: false
    )
    descriptor.usage = .renderTarget
    descriptor.storageMode = .shared
    let texture = try #require(renderer.device.makeTexture(descriptor: descriptor))

    let commandBuffer = try renderer.encodeFrame(scene: scene, into: texture)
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
    return Frame(width: width, height: height, pixels: pixels)
}

// MARK: - A synthetic field

// A small field with a fully transparent border: the eye's centre is the centre of pixel (80, 70),
// and its radius is 40 source pixels.
private let fieldWidth = 200
private let fieldHeight = 160
private let geometry = ArtGeometry(width: fieldWidth, height: fieldHeight, centre: SIMD2(80.5, 70.5), radius: 40)

/// A hard-edged mask: every pixel whose centre is within 40 source pixels of the eye's centre, and,
/// with `square`, a 12 x 12 block of pixels whose centre is 60 source pixels right of and 40 above
/// the eye's centre. An even-sized block cannot be centred on a pixel centre, so it covers pixels
/// 135 to 146 across and 25 to 36 down, half a pixel right of and below (140.5, 30.5).
private func syntheticMask(square: Bool = false) -> AlphaMask {
    var coverage = [UInt8](repeating: 0, count: fieldWidth * fieldHeight)
    for y in 0 ..< fieldHeight {
        for x in 0 ..< fieldWidth {
            let dx = x - 80
            let dy = y - 70
            let inDisc = dx * dx + dy * dy <= 40 * 40
            let inSquare = square && (135 ... 146).contains(x) && (25 ... 36).contains(y)
            if inDisc || inSquare {
                coverage[y * fieldWidth + x] = 255
            }
        }
    }
    return AlphaMask(width: fieldWidth, height: fieldHeight, coverage: coverage)
}

@MainActor
private func makeRenderer(geometry: ArtGeometry = geometry) throws -> Renderer {
    let device = try #require(MTLCreateSystemDefaultDevice())
    return try Renderer(device: device, geometry: geometry)
}

/// A renderer holding the synthetic field.
@MainActor
private func makeRenderer(square: Bool) throws -> Renderer {
    let renderer = try makeRenderer()
    let field = DistanceField(mask: syntheticMask(square: square))
    try renderer.setDistanceField(DistanceFieldTexture.make(from: field, device: renderer.device))
    return renderer
}

/// Checks that `frame` shows a disc about `centre` (in pixel-edge coordinates): every pixel whose
/// centre is within `inner` of it has `colour`, and every pixel whose centre is beyond `outer` is black.
private func expectDisc(
    _ frame: Frame,
    centre: SIMD2<Float>,
    inner: Float,
    outer: Float,
    colour: SIMD3<Float>,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    var wrongInside = 0
    var wrongOutside = 0
    for y in 0 ..< frame.height {
        for x in 0 ..< frame.width {
            let offset = SIMD2(Float(x) + 0.5, Float(y) + 0.5) - centre
            let distance = (offset * offset).sum().squareRoot()
            if distance <= inner && !frame[x, y].has(colour) { wrongInside += 1 }
            if distance > outer && !frame[x, y].isBlack { wrongOutside += 1 }
        }
    }
    #expect(wrongInside == 0, "pixels within \(inner) px not in the scene's colour", sourceLocation: sourceLocation)
    #expect(wrongOutside == 0, "pixels beyond \(outer) px not black", sourceLocation: sourceLocation)
}

// MARK: - Uniforms

@Test func uniformLayoutMatchesTheShader() throws {
    #expect(MemoryLayout<SceneUniforms>.size == 48)
    #expect(MemoryLayout<SceneUniforms>.stride == 48)
    #expect(MemoryLayout<SceneUniforms>.alignment == 16)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.resolution) == 0)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.artCentre) == 8)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.artSize) == 16)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.pixelsPerUnit) == 24)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.unitsPerSourcePixel) == 28)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colour) == 32)

    // Ask Metal for the shader's own layout of the struct.
    let device = try #require(MTLCreateSystemDefaultDevice())
    let library = try ShaderLibrary.makeLibrary(device: device)
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: Renderer.vertexFunctionName)
    descriptor.fragmentFunction = library.makeFunction(name: Renderer.fragmentFunctionName)
    descriptor.colorAttachments[0].pixelFormat = .bgr10a2Unorm
    let (_, reflection) = try device.makeRenderPipelineState(
        descriptor: descriptor, options: [.bindingInfo, .bufferTypeInfo]
    )
    let binding = try #require(
        reflection?.fragmentBindings.compactMap { $0 as? any MTLBufferBinding }.first { $0.index == 0 }
    )
    #expect(binding.bufferDataSize == MemoryLayout<SceneUniforms>.size)
    let members = try #require(binding.bufferStructType?.members)
    let offsets = Dictionary(uniqueKeysWithValues: members.map { ($0.name, $0.offset) })
    #expect(offsets == [
        "resolution": 0, "artCentre": 8, "artSize": 16,
        "pixelsPerUnit": 24, "unitsPerSourcePixel": 28, "colour": 32,
    ])
}

@Test func uniformsMapHalfTheShorterSideToOneUnit() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9))
    for (width, height, pixelsPerUnit) in [(128, 96, Float(48)), (96, 128, 48), (100, 100, 50)] {
        let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: width, height: height)
        #expect(uniforms == SceneUniforms(
            resolution: SIMD2(Float(width), Float(height)),
            artCentre: SIMD2(80.5, 70.5),
            artSize: SIMD2(200, 160),
            pixelsPerUnit: pixelsPerUnit,
            unitsPerSourcePixel: 0.0125,
            colour: SIMD4(0.2, 0.5, 0.9, 1)
        ), "\(width) x \(height)")
    }
}

// MARK: - Pipeline and field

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
    let renderer = try Renderer(device: device, library: library, geometry: geometry)
    try renderer.preparePipeline(for: .bgr10a2Unorm)
    try renderer.preparePipeline(for: .rgba8Unorm)
}

@MainActor
@Test func withoutAFieldTheFrameIsBlack() throws {
    let renderer = try makeRenderer()
    #expect(!renderer.hasDistanceField)
    let frame = try render(renderer, scene: SceneState(eyeScale: 0.5, colour: SIMD3(1, 1, 1)), width: 128, height: 96)
    #expect(frame.pixels.allSatisfy { $0 == 0xC000_0000 })
    #expect(frame[64, 48].isBlack)
}

@MainActor
@Test func fieldOfTheWrongSizeOrFormatIsRejected() throws {
    let renderer = try makeRenderer()
    func texture(_ format: MTLPixelFormat, width: Int, height: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .shaderRead
        return try #require(renderer.device.makeTexture(descriptor: descriptor))
    }
    #expect(throws: RendererError.self) {
        try renderer.setDistanceField(texture(.r16Float, width: fieldWidth - 1, height: fieldHeight))
    }
    #expect(throws: RendererError.self) {
        try renderer.setDistanceField(texture(.r16Float, width: fieldWidth, height: fieldHeight + 1))
    }
    #expect(throws: RendererError.self) {
        try renderer.setDistanceField(texture(.r32Float, width: fieldWidth, height: fieldHeight))
    }
    #expect(!renderer.hasDistanceField)

    try renderer.setDistanceField(texture(.r16Float, width: fieldWidth, height: fieldHeight))
    #expect(renderer.hasDistanceField)
}

// MARK: - Drawing

@MainActor
@Test func discIsCentredAndScaledToTheShorterSide() throws {
    let renderer = try makeRenderer(square: false)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let scene = SceneState(eyeScale: 0.5, colour: colour)

    // Radius 40 source pixels at 0.5 scene units is 24 pixels when a unit is 48.
    let landscape = try render(renderer, scene: scene, width: 128, height: 96)
    expectDisc(landscape, centre: SIMD2(64, 48), inner: 22.5, outer: 25.5, colour: colour)
    let portrait = try render(renderer, scene: scene, width: 96, height: 128)
    expectDisc(portrait, centre: SIMD2(48, 64), inner: 22.5, outer: 25.5, colour: colour)
    // Twice the pixels per unit: radius 48.
    let large = try render(renderer, scene: scene, width: 256, height: 192)
    expectDisc(large, centre: SIMD2(128, 96), inner: 46.5, outer: 49.5, colour: colour)
}

@MainActor
@Test func rightIsRightAndUpIsUp() throws {
    let renderer = try makeRenderer(square: true)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let frame = try render(renderer, scene: SceneState(eyeScale: 0.5, colour: colour), width: 128, height: 96)

    // 60 and 40 source pixels at 0.6 drawable pixels each: 36 right of and 24 above the centre.
    #expect(frame[100, 24].has(colour))
    #expect(frame[28, 24].isBlack)
    #expect(frame[100, 72].isBlack)
    #expect(frame[28, 72].isBlack)
    // The disc is drawn too.
    #expect(frame[64, 48].has(colour))
}

@MainActor
@Test func eyeScaleSizesTheDiscAndTheColourIsTheScenes() throws {
    let renderer = try makeRenderer(square: false)
    let colour = SIMD3<Float>(0.9, 0.3, 0.1)
    let frame = try render(renderer, scene: SceneState(eyeScale: 1, colour: colour), width: 128, height: 96)
    // Twice the scale of the disc test, so twice its radius, 48 pixels, and twice its bounds.
    expectDisc(frame, centre: SIMD2(64, 48), inner: 45, outer: 51, colour: colour)
}
