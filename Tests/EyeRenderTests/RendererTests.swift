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

extension Frame {
    /// The brightness of pixel (x, y), k, when the eye is drawn in `colour`, measured from the blue
    /// channel: the channel decoded to linear light, over the colour's own blue in linear light.
    func brightness(x: Int, y: Int, of colour: SIMD3<Float>) -> Double {
        Double(SceneUniforms.decode(Float(self[x, y].blue) / 1023)) / Double(SceneUniforms.decode(colour.z))
    }

    /// The eye's coverage of pixel (x, y) when it is drawn in `colour` without a glow: its brightness.
    func coverage(x: Int, y: Int, of colour: SIMD3<Float>) -> Double {
        brightness(x: x, y: y, of: colour)
    }

    /// The glow's level at pixel (x, y), G, where the eye does not cover it and the glow is drawn in
    /// `glowColour`: the blue channel decoded to linear light, over the glow colour's own blue in
    /// linear light.
    func glowLevel(x: Int, y: Int, of glowColour: SIMD3<Float>) -> Double {
        brightness(x: x, y: y, of: glowColour)
    }

    /// The red and green channels of pixel (x, y) over its blue, all decoded to linear light.
    func linearRatios(x: Int, y: Int) -> (red: Double, green: Double) {
        let pixel = self[x, y]
        let blue = Double(SceneUniforms.decode(Float(pixel.blue) / 1023))
        return (
            Double(SceneUniforms.decode(Float(pixel.red) / 1023)) / blue,
            Double(SceneUniforms.decode(Float(pixel.green) / 1023)) / blue
        )
    }
}

@MainActor
private func render(_ renderer: Renderer, scene: SceneState, width: Int, height: Int) throws -> Frame {
    let texture = try renderTexture(renderer, scene: scene, width: width, height: height, pixelFormat: .bgr10a2Unorm)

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

/// Renders `scene` into a new `width` x `height` texture of `pixelFormat` and waits for it.
@MainActor
private func renderTexture(
    _ renderer: Renderer,
    scene: SceneState,
    width: Int,
    height: Int,
    pixelFormat: MTLPixelFormat
) throws -> any MTLTexture {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: pixelFormat, width: width, height: height, mipmapped: false
    )
    descriptor.usage = .renderTarget
    descriptor.storageMode = .shared
    let texture = try #require(renderer.device.makeTexture(descriptor: descriptor))

    let commandBuffer = try renderer.encodeFrame(scene: scene, into: texture)
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    #expect(commandBuffer.status == .completed)
    #expect(commandBuffer.error == nil)
    return texture
}

// MARK: - A synthetic field

// A small field with a fully transparent border: the eye's centre is the centre of pixel (80, 70),
// and its radius is 40 source pixels. No hole, and a rim so far out that the haze's reach never
// applies, so neither shapes the glow.
private let fieldWidth = 200
private let fieldHeight = 160
private let geometry = ArtGeometry(
    width: fieldWidth, height: fieldHeight, centre: SIMD2(80.5, 70.5), radius: 40, holeRadius: 0, rimRadius: 1e6
)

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
    try makeRenderer(mask: syntheticMask(square: square), geometry: geometry)
}

/// A renderer holding the field of `mask`, laid out as `geometry`.
@MainActor
private func makeRenderer(mask: AlphaMask, geometry: ArtGeometry) throws -> Renderer {
    let renderer = try makeRenderer(geometry: geometry)
    let field = DistanceField(mask: mask)
    try renderer.setDistanceField(DistanceFieldTexture.make(from: field, device: renderer.device))
    return renderer
}

/// A hard-edged mask of `width` x `height` pixels, covering the pixels `covered` is true for.
private func hardMask(width: Int, height: Int, covered: (Int, Int) -> Bool) -> AlphaMask {
    var coverage = [UInt8](repeating: 0, count: width * height)
    for y in 0 ..< height {
        for x in 0 ..< width where covered(x, y) {
            coverage[y * width + x] = 255
        }
    }
    return AlphaMask(width: width, height: height, coverage: coverage)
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
    #expect(MemoryLayout<SceneUniforms>.size == 320)
    #expect(MemoryLayout<SceneUniforms>.stride == 320)
    #expect(MemoryLayout<SceneUniforms>.alignment == 16)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.resolution) == 0)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.artCentre) == 8)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.artSize) == 16)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.pixelsPerUnit) == 24)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.unitsPerSourcePixel) == 28)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.edgeSamples) == 32)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.ditherStep) == 36)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.haloStrength) == 40)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.haloRadius) == 44)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.hazeStrength) == 48)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.hazeRadius) == 52)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.hazeReach) == 56)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.rimRadius) == 60)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.holeRadius) == 64)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.hazeOnset) == 68)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.wobbleStrength) == 72)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.bulge) == 76)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colour) == 80)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.glowColour) == 96)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.wobblePhases) == 112)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.ringRadii) == 128)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.ringStrengths) == 144)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.ringWidth) == 160)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.bulgeRadius) == 164)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.rayStrength) == 168)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.rayLength) == 172)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.rayOnset) == 176)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.sparkStrength) == 180)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.rayShimmer) == 184)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.rayShimmerPhase) == 188)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.emberColour) == 192)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.emberStrength) == 208)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colourBandWidth) == 212)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.beamStrength) == 216)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.padding0) == 220)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colourBand0) == 224)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colourBand1) == 240)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colourBand2) == 256)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colourBand3) == 272)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colourBandRadii) == 288)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.beamColour) == 304)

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
        "pixelsPerUnit": 24, "unitsPerSourcePixel": 28, "edgeSamples": 32,
        "ditherStep": 36, "haloStrength": 40, "haloRadius": 44, "hazeStrength": 48,
        "hazeRadius": 52, "hazeReach": 56, "rimRadius": 60, "holeRadius": 64, "hazeOnset": 68,
        "wobbleStrength": 72, "bulge": 76, "colour": 80, "glowColour": 96, "wobblePhases": 112,
        "ringRadii": 128, "ringStrengths": 144, "ringWidth": 160, "bulgeRadius": 164,
        "rayStrength": 168, "rayLength": 172, "rayOnset": 176, "sparkStrength": 180,
        "rayShimmer": 184, "rayShimmerPhase": 188, "emberColour": 192, "emberStrength": 208,
        "colourBandWidth": 212, "beamStrength": 216, "padding0": 220, "colourBand0": 224, "colourBand1": 240,
        "colourBand2": 256, "colourBand3": 272, "colourBandRadii": 288, "beamColour": 304,
    ])
}

@Test func uniformsMapHalfTheShorterSideToOneUnit() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9))
    let linear = SIMD4(SceneUniforms.decode(0.2), SceneUniforms.decode(0.5), SceneUniforms.decode(0.9), 1)
    let glow = SceneState.restGlowColour
    let linearGlow = SIMD4(SceneUniforms.decode(glow.x), SceneUniforms.decode(glow.y), SceneUniforms.decode(glow.z), 1)
    // 0.6 and 0.625 drawable pixels per source pixel: a 2 x 2 grid of taps.
    for (width, height, pixelsPerUnit) in [(128, 96, Float(48)), (96, 128, 48), (100, 100, 50)] {
        let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: width, height: height)
        #expect(uniforms == SceneUniforms(
            resolution: SIMD2(Float(width), Float(height)),
            artCentre: SIMD2(80.5, 70.5),
            artSize: SIMD2(200, 160),
            pixelsPerUnit: pixelsPerUnit,
            unitsPerSourcePixel: 0.0125,
            edgeSamples: 2,
            ditherStep: 0,
            haloStrength: 0,
            // The default glow lengths, 0.018, 0.10 and 0.15 scene units, in source pixels of 0.0125
            // units, worked out as the initialiser does.
            haloRadius: 0.018 / uniforms.unitsPerSourcePixel,
            hazeStrength: 0,
            hazeRadius: 0.10 / uniforms.unitsPerSourcePixel,
            hazeReach: 0.15 / uniforms.unitsPerSourcePixel,
            rimRadius: 1e6,
            holeRadius: 0,
            hazeOnset: 0,
            wobbleStrength: 0,
            bulge: 0,
            colour: linear,
            glowColour: linearGlow,
            wobblePhases: .zero,
            ringRadii: .zero,
            ringStrengths: .zero,
            ringWidth: 0.07,
            bulgeRadius: 0.3,
            rayStrength: 0,
            rayLength: 0.3,
            rayOnset: 0,
            // The default band width, 0.08 eye radii, in source pixels of an eye 40 of them in radius.
            colourBandWidth: 0.08 * 40
        ), "\(width) x \(height)")
    }
}

@Test func edgeSamplesGrowAsTheEyeIsDrawnSmaller() {
    let cases: [(Float, UInt32)] = [
        (3.0, 1), (1.131, 1), (1.0, 1), (0.99, 2), (0.5, 2),
        (0.49, 3), (0.34, 3), (0.33, 4), (0.25, 4), (0.05, 4),
    ]
    for (s, expected) in cases {
        #expect(SceneUniforms.edgeSamples(pixelsPerSourcePixel: s) == expected, "\(s) drawable pixels per source pixel")
    }
}

// MARK: - Colour

@Test func colourIsDecodedToLinearLight() {
    #expect(SceneUniforms.decode(0) == 0)
    #expect(SceneUniforms.decode(1) == 1)
    #expect(abs(SceneUniforms.decode(0.5) - 0.21404) <= 1e-4)

    let rest = SceneState.rest.colour
    let uniforms = SceneUniforms(scene: .rest, geometry: geometry, width: 128, height: 96)
    #expect(uniforms.colour == SIMD4(
        SceneUniforms.decode(rest.x), SceneUniforms.decode(rest.y), SceneUniforms.decode(rest.z), 1
    ))
}

@MainActor
@Test func frameStoresTheScenesEncodedColour() throws {
    let renderer = try makeRenderer(square: false)
    // White passes through the shoulder: every channel is the shoulder's value for 1, encoded.
    let white = SceneUniforms.encode(SceneUniforms.shoulder(1))
    let colours: [(scene: SIMD3<Float>, stored: SIMD3<Float>)] = [
        (SIMD3(0.4, 4.0 / 15.0, 2.0 / 3.0), SIMD3(0.4, 4.0 / 15.0, 2.0 / 3.0)),
        (SIMD3(0.2, 0.5, 0.9), SIMD3(0.2, 0.5, 0.9)),
        (SIMD3(1, 1, 1), SIMD3(white, white, white)),
    ]
    #expect(Int((white * 1023).rounded()) == 989)
    for (colour, stored) in colours {
        let frame = try render(renderer, scene: SceneState(eyeScale: 0.5, colour: colour), width: 128, height: 96)
        // The disc's centre, 24 pixels inside its edge, and a corner, 40 pixels outside it.
        #expect(frame[64, 48].has(stored), "\(colour): \(frame[64, 48])")
        #expect(frame[2, 2].isBlack, "\(colour): \(frame[2, 2])")
        #expect((0 ..< frame.height).allSatisfy { y in (0 ..< frame.width).allSatisfy { frame[$0, y].alpha == 3 } })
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

// MARK: - The edge

/// The texture the renderer was given for `mask`, as a reference reads it.
@MainActor
private func storedField(of mask: AlphaMask, device: any MTLDevice) throws -> StoredField {
    try StoredField(DistanceFieldTexture.make(from: DistanceField(mask: mask), device: device))
}

@MainActor
@Test func straightEdgeIsOnePixelWideWhenMagnified() throws {
    // A 64 x 64 field covered left of x = 32: texels 0 to 31 are inside, 32 to 63 outside, so the
    // field is x - 32 exactly and the edge is at source x = 32.
    let mask = hardMask(width: 64, height: 64) { x, _ in x < 32 }
    // A 130 x 128 target makes a scene unit 64 pixels, and an eye scale of 3 over a radius of 64 makes
    // a source pixel 3 / 64 units: s = 64 * 3 / 64 = 3 exactly. Source x maps to drawable
    // x = 65 + 3 * (source x - centre x), so the edge lands at 65 + 3 * (32 - centre x). A centre of
    // 40.25 puts it at exactly 40.25; the other centres are within a float's rounding of theirs.
    let scene = SceneState(eyeScale: 3, colour: SIMD3(0.2, 0.5, 0.9))
    for edge in [40.25, 40.5, 40.9] {
        let centreX = Float(32 + (65 - edge) / 3)
        let geometry = ArtGeometry(width: 64, height: 64, centre: SIMD2(centreX, 32), radius: 64)
        let renderer = try makeRenderer(mask: mask, geometry: geometry)
        let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 130, height: 128)
        #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 3)
        let frame = try render(renderer, scene: scene, width: 130, height: 128)

        let y = 64
        var worst = 0.0
        for x in 0 ..< frame.width {
            let expected = min(max(edge - Double(x), 0), 1)
            worst = max(worst, abs(frame.coverage(x: x, y: y, of: scene.colour) - expected))
        }
        #expect(worst <= 0.02, "edge at \(edge): coverage off by up to \(worst)")
    }
}

@MainActor
@Test func thinBarKeepsItsWidthWhenDrawnSmall() throws {
    // A bar 2 source pixels wide (x from 31 to 33) and 200 long (y from 40 to 240), in a 64 x 280 field.
    let mask = hardMask(width: 64, height: 280) { x, y in (31 ... 32).contains(x) && (40 ..< 240).contains(y) }
    // A 128 x 128 target makes a scene unit 64 pixels, and an eye scale of 0.25 over a radius of 64
    // makes a source pixel 1 / 256 units: s = 0.25 exactly, a 4 x 4 grid. The bar is half a pixel wide.
    let scene = SceneState(eyeScale: 0.25, colour: SIMD3(0.2, 0.5, 0.9))
    // Moving the centre right by 0, 1 and 2.5 source pixels puts the bar's middle at drawable
    // x = 64, 63.75 and 63.375: across a pixel boundary, against one, and inside a pixel.
    for shift: Float in [0, 1, 2.5] {
        let geometry = ArtGeometry(width: 64, height: 280, centre: SIMD2(32 + shift, 140), radius: 64)
        let renderer = try makeRenderer(mask: mask, geometry: geometry)
        let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 128)
        #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 0.25)
        #expect(uniforms.edgeSamples == 4)
        let frame = try render(renderer, scene: scene, width: 128, height: 128)

        // Row y spans source y from 140 + 4 (y - 64) to 140 + 4 (y - 63). Rows 40 to 87 lie within the
        // bar, at least a pixel from either end.
        var sums: [Double] = []
        for y in 40 ... 87 {
            sums.append((0 ..< frame.width).reduce(0.0) { $0 + frame.coverage(x: $1, y: y, of: scene.colour) })
        }
        let low = sums.min() ?? 0
        let high = sums.max() ?? 0
        #expect(sums.count == 48)
        #expect(low >= 0.45 && high <= 0.55, "shift \(shift): row sums from \(low) to \(high)")
    }
}

@MainActor
@Test func discKeepsItsAreaAndCentreAtEveryScale() throws {
    let renderer = try makeRenderer(square: false)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // The disc's radius is 40 source pixels and the geometry's radius 40, so s is the scene unit's
    // pixels times the eye scale: 32 * 0.375 = 0.3, 64 * 0.625 = 1 and 128 * 0.78125 = 2.5.
    let cases: [(s: Double, eyeScale: Float, width: Int, height: Int)] = [
        (0.3, 0.375, 96, 64), (1, 0.625, 160, 128), (2.5, 0.78125, 288, 256),
    ]
    for (s, eyeScale, width, height) in cases {
        let frame = try render(renderer, scene: SceneState(eyeScale: eyeScale, colour: colour), width: width, height: height)
        var area = 0.0
        var moment = SIMD2<Double>(0, 0)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let coverage = frame.coverage(x: x, y: y, of: colour)
                area += coverage
                moment += coverage * SIMD2(Double(x) + 0.5, Double(y) + 0.5)
            }
        }
        let expectedArea = Double.pi * (40 * s) * (40 * s)
        #expect(abs(area / expectedArea - 1) <= 0.01, "s = \(s): area \(area) against \(expectedArea)")
        let offset = moment / area - SIMD2(Double(width), Double(height)) / 2
        #expect(abs(offset.x) <= 0.05 && abs(offset.y) <= 0.05, "s = \(s): centroid off by \(offset)")
    }
}

/// A hard-edged shape with thin parts, in a 240 x 200 field: a disc of radius 30 about (120.5, 100.5),
/// spokes from it 1 pixel wide to the right, 2 wide upwards, about 3 wide down and to the left and
/// about 1 wide on a slant down and to the right, and a 14 x 14 square up and to the right, so the
/// shape is not symmetric.
private func spokedMask() -> AlphaMask {
    hardMask(width: 240, height: 200) { x, y in
        let px = Double(x) + 0.5 - 120.5
        let py = Double(y) + 0.5 - 100.5
        if px * px + py * py <= 30 * 30 { return true }
        if y == 100 && (120 ... 200).contains(x) { return true }
        if (120 ... 121).contains(x) && (20 ... 100).contains(y) { return true }
        // Along (-1, 1) / sqrt 2 for 85 pixels, within 1.5 of the line.
        let along = (-px + py) / 2.squareRoot()
        let across = (px + py) / 2.squareRoot()
        if along >= 0 && along <= 85 && abs(across) <= 1.5 { return true }
        // Along (0.8, 0.6) for 90 pixels, within 0.5 of the line.
        let slant = 0.8 * px + 0.6 * py
        let off = -0.6 * px + 0.8 * py
        if slant >= 0 && slant <= 90 && abs(off) <= 0.5 { return true }
        return (170 ..< 184).contains(x) && (30 ..< 44).contains(y)
    }
}

@MainActor
@Test func coverageMatchesTheReferenceOnThinShapes() throws {
    let mask = spokedMask()
    let geometry = ArtGeometry(width: 240, height: 200, centre: SIMD2(120.5, 100.5), radius: 90)
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // s = the scene unit's pixels * eye scale / 90: 30 * 0.66 / 90 = 0.22, 60 * 0.9 / 90 = 0.6,
    // 100 * 1.017 / 90 = 1.13 and 128 * 1.8984 / 90 = 2.7.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let scene = SceneState(eyeScale: eyeScale, colour: colour)
        let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: width, height: height)
        let s = uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel
        let frame = try render(renderer, scene: scene, width: width, height: height)
        let reference = ReferenceCoverage(field: field, uniforms: uniforms)
        var worst = 0.0
        for y in 0 ..< height {
            for x in 0 ..< width {
                worst = max(worst, abs(frame.coverage(x: x, y: y, of: colour) - reference[x, y]))
            }
        }
        #expect(worst <= 0.03, "s = \(s): coverage off the reference by up to \(worst)")
    }
}

// MARK: - Glow, shoulder and dither

/// The largest differences between every pixel's brightness and the reference's: over the pixels
/// the reference has no coverage of at all, and over the rest.
private func worstDifferences(
    _ frame: Frame,
    from reference: ReferenceCoverage,
    colour: SIMD3<Float>
) -> (uncovered: Double, covered: Double) {
    var uncovered = 0.0
    var covered = 0.0
    for y in 0 ..< frame.height {
        for x in 0 ..< frame.width {
            let difference = abs(frame.brightness(x: x, y: y, of: colour) - reference.brightness(x: x, y: y))
            if reference[x, y] == 0 {
                uncovered = max(uncovered, difference)
            } else {
                covered = max(covered, difference)
            }
        }
    }
    return (uncovered, covered)
}

/// Renders `scene` with `renderer`, whose field `field` is, and checks every pixel's brightness against
/// the reference: within 0.005 where the reference has no coverage at all, and within 0.03 elsewhere.
@MainActor
@discardableResult
private func expectReferenceBounds(
    _ renderer: Renderer,
    field: StoredField,
    scene: SceneState,
    width: Int,
    height: Int,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> (frame: Frame, reference: ReferenceCoverage) {
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: width, height: height)
    let s = uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel
    let frame = try render(renderer, scene: scene, width: width, height: height)
    let reference = ReferenceCoverage(field: field, uniforms: uniforms)
    let worst = worstDifferences(frame, from: reference, colour: scene.colour)
    #expect(
        worst.uncovered <= 0.005,
        "s = \(s): off the reference by up to \(worst.uncovered) where it has no coverage",
        sourceLocation: sourceLocation
    )
    #expect(
        worst.covered <= 0.03,
        "s = \(s): off the reference by up to \(worst.covered) elsewhere",
        sourceLocation: sourceLocation
    )
    return (frame, reference)
}

@Test func uniformsCarryTheGlowAndTheDither() {
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let glowColour = SIMD3<Float>(0.605, 0.574, 0.972)
    let scene = SceneState(
        eyeScale: 0.5, colour: colour, glowColour: glowColour,
        haloStrength: 0.3, haloRadius: 0.02, hazeStrength: 0.4, hazeRadius: 0.1, hazeReach: 0.15
    )
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96, ditherStep: 1.0 / 1023)
    // The lengths are 0.02, 0.1 and 0.15 scene units at 0.5 / 40 = 0.0125 units per source pixel. A
    // float's rounding leaves 0.02 / 0.0125 one step short of 1.6, so they are compared to within it.
    func near(_ value: Float, _ expected: Float) -> Bool { abs(value - expected) <= 1e-6 * expected }
    #expect(uniforms.unitsPerSourcePixel == 0.0125)
    #expect(near(uniforms.haloStrength, 0.3), "\(uniforms.haloStrength)")
    #expect(near(uniforms.haloRadius, 1.6), "\(uniforms.haloRadius)")
    #expect(near(uniforms.hazeStrength, 0.4), "\(uniforms.hazeStrength)")
    #expect(near(uniforms.hazeRadius, 8), "\(uniforms.hazeRadius)")
    #expect(near(uniforms.hazeReach, 12), "\(uniforms.hazeReach)")
    // Without an onset the uniforms carry 0, which the shader takes as none; with one, its length in
    // source pixels; and a negative one counts as none.
    #expect(uniforms.hazeOnset == 0)
    var withOnset = scene
    withOnset.hazeOnset = 0.05
    #expect(near(SceneUniforms(scene: withOnset, geometry: geometry, width: 128, height: 96).hazeOnset, 4))
    withOnset.hazeOnset = -0.05
    #expect(SceneUniforms(scene: withOnset, geometry: geometry, width: 128, height: 96).hazeOnset == 0)
    #expect(uniforms.ditherStep == 1.0 / 1023)
    #expect(uniforms.glowColour == SIMD4(
        SceneUniforms.decode(glowColour.x), SceneUniforms.decode(glowColour.y), SceneUniforms.decode(glowColour.z), 1
    ))
    // The hole's and the core's radii are the geometry's, unchanged.
    #expect(uniforms.rimRadius == geometry.rimRadius)
    #expect(uniforms.holeRadius == geometry.holeRadius)
    var shaped = geometry
    shaped.holeRadius = 12
    shaped.rimRadius = 30
    let shapedUniforms = SceneUniforms(scene: scene, geometry: shaped, width: 128, height: 96)
    #expect(shapedUniforms.holeRadius == 12)
    #expect(shapedUniforms.rimRadius == 30)

    var negative = scene
    negative.haloStrength = -0.2
    negative.hazeStrength = -0.1
    let negativeUniforms = SceneUniforms(scene: negative, geometry: geometry, width: 128, height: 96)
    #expect(negativeUniforms.haloStrength == 0)
    #expect(negativeUniforms.hazeStrength == 0)
    #expect(SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96).ditherStep == 0)

    #expect(Renderer.ditherStep(for: .bgr10a2Unorm) == 1.0 / 1023)
    #expect(Renderer.ditherStep(for: .rgb10a2Unorm) == 1.0 / 1023)
    #expect(Renderer.ditherStep(for: .bgra8Unorm) == 1.0 / 255)
    #expect(Renderer.ditherStep(for: .rgba8Unorm) == 1.0 / 255)
    #expect(Renderer.ditherStep(for: .rgba16Float) == 0)
}

@Test func encodeInvertsDecodeAndTheShoulderBendsOnlyAboveTheKnee() {
    for x: Float in [0, 0.002, 0.04, 0.2, 0.5, 1] {
        let roundTrip = SceneUniforms.encode(SceneUniforms.decode(x))
        #expect(abs(roundTrip - x) <= 1e-5, "\(x) comes back as \(roundTrip)")
    }
    for x: Float in [0, 0.4, 0.8] {
        #expect(SceneUniforms.shoulder(x) == x)
    }
    #expect(abs(SceneUniforms.shoulder(1) - 0.92642) <= 1e-4)
    #expect(abs(SceneUniforms.shoulder(2) - 0.99950) <= 1e-4)
    // Never past 1, however bright: a float cannot hold a value between 1 - 2^-24 and 1, so from an
    // input of about 3.83 on the curve rounds to 1 itself.
    for step in 0 ... 1000 {
        let x = Float(step) * 0.1
        #expect(SceneUniforms.shoulder(x) <= 1, "shoulder(\(x)) = \(SceneUniforms.shoulder(x))")
    }
}

/// A 256 x 64 field covered left of x = 32, so the field is x - 32 exactly. A 400 x 128 target makes
/// a scene unit 64 pixels, and an eye scale of 1 over a radius of 64 makes s = 1 exactly, with 1 / 64
/// scene units per source pixel; a centre of (132, 32) maps source x to drawable x - 100, so the edge
/// lands at drawable x = 100. No hole, and the haze's reach never applies.
@MainActor
private func straightEdgeRenderer() throws -> Renderer {
    let mask = hardMask(width: 256, height: 64) { x, _ in x < 32 }
    let geometry = ArtGeometry(
        width: 256, height: 64, centre: SIMD2(132, 32), radius: 64, holeRadius: 0, rimRadius: 1e6
    )
    return try makeRenderer(mask: mask, geometry: geometry)
}

@MainActor
@Test func haloFallsAwayFromAStraightEdge() throws {
    let renderer = try straightEdgeRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // 6 source pixels at 1 / 64 scene units each.
    let scene = SceneState(eyeScale: 1, colour: colour, haloStrength: 0.5, haloRadius: 6.0 / 64)
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: 400, height: 128)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    #expect(uniforms.haloRadius == 6)
    #expect(uniforms.hazeStrength == 0)
    let frame = try render(renderer, scene: scene, width: 400, height: 128)

    let y = 64
    for d in [0.5, 5.5, 12.5, 30.5] {
        let x = 100 + Int(d)
        let expected = 0.5 * exp(-d / 6)
        let measured = frame.glowLevel(x: x, y: y, of: scene.glowColour)
        #expect(abs(measured - expected) <= 0.004, "\(d) px outside: G \(measured) against \(expected)")
    }
}

@MainActor
@Test func hazeFallsAwayFromAStraightEdge() throws {
    let renderer = try straightEdgeRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // 40 source pixels at 1 / 64 scene units each.
    let scene = SceneState(eyeScale: 1, colour: colour, hazeStrength: 0.5, hazeRadius: 40.0 / 64)
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: 400, height: 128)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    #expect(uniforms.hazeRadius == 40)
    #expect(uniforms.haloStrength == 0)
    let frame = try render(renderer, scene: scene, width: 400, height: 128)

    let y = 64
    for d in [0.5, 20.5, 40.5, 80.5, 160.5] {
        let x = 100 + Int(d)
        let expected = 0.5 * exp(-d / 40)
        let measured = frame.glowLevel(x: x, y: y, of: scene.glowColour)
        #expect(abs(measured - expected) <= 0.004, "\(d) px outside: G \(measured) against \(expected)")
    }

    var worstRise = 0.0
    for x in 100 ..< frame.width - 1 {
        let rise = frame.glowLevel(x: x + 1, y: y, of: scene.glowColour) - frame.glowLevel(x: x, y: y, of: scene.glowColour)
        worstRise = max(worstRise, rise)
    }
    #expect(worstRise <= 0.002, "G rises by up to \(worstRise) moving away from the edge")
}

@MainActor
@Test func hazeBuildsUpOverItsOnset() throws {
    let renderer = try straightEdgeRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // A radius of 40 source pixels and an onset of 10, at 1 / 64 scene units each.
    let scene = SceneState(
        eyeScale: 1, colour: colour, hazeStrength: 0.5, hazeRadius: 40.0 / 64, hazeOnset: 10.0 / 64
    )
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: 400, height: 128)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    #expect(uniforms.hazeRadius == 40)
    #expect(uniforms.hazeOnset == 10)
    let frame = try render(renderer, scene: scene, width: 400, height: 128)

    // The haze starts from nothing at the edge, peaks about 16 pixels out and then falls away.
    let y = 64
    func level(_ d: Double) -> Double { frame.glowLevel(x: 100 + Int(d), y: y, of: scene.glowColour) }
    for d in [0.5, 2.5, 5.5, 16.5, 40.5, 80.5, 160.5] {
        let expected = 0.5 * (1 - exp(-d / 10)) * exp(-d / 40)
        #expect(abs(level(d) - expected) <= 0.004, "\(d) px outside: G \(level(d)) against \(expected)")
    }
    // A gap 5 pixels wide is never more than 2.5 pixels from an edge: the haze there is under half
    // its peak (0.104 against 0.267 by the formula), where without an onset it would be nearly all
    // of its strength.
    #expect(level(2.5) < level(16.5) / 2, "G \(level(2.5)) 2.5 px out against \(level(16.5)) at the peak")
}

@MainActor
@Test func hazeFadesBeyondTheRimOfTheCore() throws {
    // A disc of radius 30 source pixels about the centre of a 256 x 256 field, with the core's rim on
    // its edge. A 256 x 256 target makes a scene unit 128 pixels, and an eye scale of 0.25 over a
    // radius of 32 makes a source pixel 1 / 128 units: s = 1 exactly, and source and drawable pixels
    // coincide.
    let mask = hardMask(width: 256, height: 256) { x, y in
        let dx = Double(x) + 0.5 - 128
        let dy = Double(y) + 0.5 - 128
        return dx * dx + dy * dy <= 30 * 30
    }
    let geometry = ArtGeometry(
        width: 256, height: 256, centre: SIMD2(128, 128), radius: 32, holeRadius: 0, rimRadius: 30
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // 20 and 15 source pixels.
    let scene = SceneState(
        eyeScale: 0.25, colour: colour, hazeStrength: 0.5, hazeRadius: 20.0 / 128, hazeReach: 15.0 / 128
    )
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 256, height: 256)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    #expect(uniforms.hazeRadius == 20)
    #expect(uniforms.hazeReach == 15)
    let (frame, _) = try expectReferenceBounds(renderer, field: field, scene: scene, width: 256, height: 256)

    // Along row 128, whose pixel centres are half a pixel below the centre.
    let y = 128
    for x in [167, 177, 197] {
        let dx = Double(x) + 0.5 - 128
        let d = (dx * dx + 0.25).squareRoot() - 30
        let expected = 0.5 * exp(-d / 20) * exp(-d / 15)
        let measured = frame.glowLevel(x: x, y: y, of: scene.glowColour)
        #expect(abs(measured - expected) <= 0.02, "\(d) px outside: G \(measured) against \(expected)")
    }
}

@MainActor
@Test func noGlowWithinTheHole() throws {
    // A ring covered between 20 and 45 source pixels from the centre of a 128 x 128 field, with a gap
    // 6 source pixels wide cut through it to the right of the centre, along rows 61 to 66. An eye
    // scale of 1 over a radius of 64 makes a source pixel 1 / 64 units: s = 1 on a 128 x 128 target
    // and 2.5 on a 320 x 320 one.
    let mask = hardMask(width: 128, height: 128) { x, y in
        let dx = Double(x) + 0.5 - 64
        let dy = Double(y) + 0.5 - 64
        let distance = (dx * dx + dy * dy).squareRoot()
        let inGap = dx > 0 && abs(dy) < 3
        return distance > 20 && distance < 45 && !inGap
    }
    let geometry = ArtGeometry(
        width: 128, height: 128, centre: SIMD2(64, 64), radius: 64, holeRadius: 20, rimRadius: 1e6
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // A halo of 4 source pixels and a haze of 30.
    let scene = SceneState(
        eyeScale: 1, colour: colour, haloStrength: 0.3, haloRadius: 4.0 / 64, hazeStrength: 0.4, hazeRadius: 30.0 / 64
    )

    for (s, size) in [(1.0, 128), (2.5, 320)] {
        let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: size, height: size)
        #expect(Double(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel) == s)
        let (frame, _) = try expectReferenceBounds(renderer, field: field, scene: scene, width: size, height: size)

        let centre = Double(size) / 2
        var inHole = 0
        var notBlack = 0
        for y in 0 ..< size {
            for x in 0 ..< size {
                let dx = Double(x) + 0.5 - centre
                let dy = Double(y) + 0.5 - centre
                guard (dx * dx + dy * dy).squareRoot() <= 18 * s else { continue }
                inHole += 1
                if !frame[x, y].isBlack { notBlack += 1 }
            }
        }
        #expect(inHole > 0)
        #expect(notBlack == 0, "s = \(s): \(notBlack) of \(inHole) pixels within 18 source pixels are not black")

        /// The pixel whose centre is nearest `along` source pixels right of the centre, in the gap.
        func gapPixel(_ along: Double) -> (x: Int, y: Int) {
            (Int((centre + along * s).rounded(.down)), Int(centre))
        }
        // The mask is the hole's own size: black up to the hole's radius, and the glow back in the gap
        // just beyond 1.25 hole radii, 25 source pixels, and further out.
        let near = gapPixel(18.5)
        let nearDistance = (Double(near.x) + 0.5 - centre) / s
        #expect(nearDistance <= 20)
        #expect(frame[near.x, near.y].isBlack, "s = \(s): \(nearDistance) source px out in the gap: \(frame[near.x, near.y])")
        for along in [26.0, 40.0] {
            let lit = gapPixel(along)
            #expect(!frame[lit.x, lit.y].isBlack, "s = \(s): \(along) source px out in the gap is black")
        }
    }
}

@MainActor
@Test func glowIsDrawnInItsOwnColour() throws {
    let renderer = try straightEdgeRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let y = 64
    for glowColour: SIMD3<Float> in [SIMD3(0.605, 0.574, 0.972), SIMD3(0.9, 0.3, 0.5)] {
        let scene = SceneState(
            eyeScale: 1, colour: colour, glowColour: glowColour, hazeStrength: 0.5, hazeRadius: 40.0 / 64
        )
        let frame = try render(renderer, scene: scene, width: 400, height: 128)
        // Half a pixel outside the edge.
        let ratios = frame.linearRatios(x: 100, y: y)
        let blue = Double(SceneUniforms.decode(glowColour.z))
        let red = Double(SceneUniforms.decode(glowColour.x)) / blue
        let green = Double(SceneUniforms.decode(glowColour.y)) / blue
        #expect(abs(ratios.red - red) <= 0.02, "\(glowColour): red / blue \(ratios.red) against \(red)")
        #expect(abs(ratios.green - green) <= 0.02, "\(glowColour): green / blue \(ratios.green) against \(green)")
        // 50 pixels inside, the eye's own colour.
        #expect(frame[50, y].has(colour), "\(glowColour): \(frame[50, y])")
    }
}

@MainActor
@Test func glowMatchesTheReferenceOnThinShapes() throws {
    let mask = spokedMask()
    let geometry = ArtGeometry(
        width: 240, height: 200, centre: SIMD2(120.5, 100.5), radius: 90, holeRadius: 8, rimRadius: 30
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // The scales of coverageMatchesTheReferenceOnThinShapes: s = 0.22, 0.6, 1.13 and 2.7.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let scene = SceneState(
            eyeScale: eyeScale, colour: colour,
            haloStrength: 0.3, haloRadius: 0.02, hazeStrength: 0.4, hazeRadius: 0.1, hazeReach: 0.15
        )
        try expectReferenceBounds(renderer, field: field, scene: scene, width: width, height: height)
    }
}

/// A disc of radius 15 in a 96 x 96 field, drawn at s = 1 (a scene unit of 150 pixels, 0.1 / 15 units
/// per source pixel) on a 400 x 300 target: the field covers only the middle 96 x 96 pixels.
@MainActor
private func smallDiscRenderer() throws -> (renderer: Renderer, field: StoredField) {
    let mask = hardMask(width: 96, height: 96) { x, y in
        let dx = Double(x) + 0.5 - 48
        let dy = Double(y) + 0.5 - 48
        return dx * dx + dy * dy <= 15 * 15
    }
    let geometry = ArtGeometry(width: 96, height: 96, centre: SIMD2(48, 48), radius: 15, holeRadius: 0, rimRadius: 1e6)
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    return (renderer, try storedField(of: mask, device: renderer.device))
}

@MainActor
@Test func glowReachesBeyondTheFieldsBorder() throws {
    let (renderer, field) = try smallDiscRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // 60 source pixels.
    let scene = SceneState(eyeScale: 0.1, colour: colour, hazeStrength: 0.6, hazeRadius: 0.4)
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: 400, height: 300)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    #expect(abs(uniforms.hazeRadius - 60) <= 1e-3)
    #expect(uniforms.haloStrength == 0)
    try expectReferenceBounds(renderer, field: field, scene: scene, width: 400, height: 300)
}

@MainActor
@Test func withoutGlowStrengthsThereIsNoGlow() throws {
    let renderer = try makeRenderer(square: false)
    let field = try storedField(of: syntheticMask(), device: renderer.device)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let scene = SceneState(eyeScale: 0.5, colour: colour, haloStrength: 0, hazeStrength: 0)
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96)
    let frame = try render(renderer, scene: scene, width: 128, height: 96)

    // A corner, 40 pixels outside the disc.
    #expect(frame[2, 2].isBlack, "\(frame[2, 2])")
    // Every pixel is the eye's coverage alone, as at M4.3.
    let reference = ReferenceCoverage(field: field, uniforms: uniforms)
    var worst = 0.0
    for y in 0 ..< frame.height {
        for x in 0 ..< frame.width {
            worst = max(worst, abs(frame.coverage(x: x, y: y, of: colour) - reference[x, y]))
        }
    }
    #expect(worst <= 0.03, "coverage off the reference by up to \(worst)")
    // The glow's colour and lengths alone change nothing.
    var otherGlow = scene
    otherGlow.glowColour = SIMD3(1, 1, 1)
    otherGlow.haloRadius = 2
    otherGlow.hazeRadius = 2
    otherGlow.hazeReach = 0.01
    #expect(try render(renderer, scene: otherGlow, width: 128, height: 96) == frame)
}

@MainActor
@Test func shoulderScalesABrightColourWithoutChangingItsHue() throws {
    let renderer = try makeRenderer(square: false)
    // Red is 1 in linear light, at the shoulder's input of 1; all three channels are scaled alike.
    for colour: SIMD3<Float> in [SIMD3(1, 0.5, 0.25), SIMD3(1, 1, 1)] {
        let frame = try render(renderer, scene: SceneState(eyeScale: 0.5, colour: colour), width: 128, height: 96)
        let pixel = frame[64, 48]
        func expected(_ channel: Float) -> Int {
            let bent = SceneUniforms.decode(channel) * SceneUniforms.shoulder(1) / 1
            return Int((SceneUniforms.encode(bent) * 1023).rounded())
        }
        #expect(abs(pixel.red - expected(colour.x)) <= 1, "\(colour): red \(pixel.red), not \(expected(colour.x))")
        #expect(abs(pixel.green - expected(colour.y)) <= 1, "\(colour): green \(pixel.green), not \(expected(colour.y))")
        #expect(abs(pixel.blue - expected(colour.z)) <= 1, "\(colour): blue \(pixel.blue), not \(expected(colour.z))")
    }
}

/// A 64 x 1024 field covered left of x = 8, drawn at s = 1 onto a 64 x 1024 target so that source
/// and drawable pixels coincide, with a haze of strength 0.5 and a radius of 16 source pixels, and no
/// halo.
@MainActor
private func ditherScene() throws -> (renderer: Renderer, scene: SceneState) {
    let mask = hardMask(width: 64, height: 1024) { x, _ in x < 8 }
    let geometry = ArtGeometry(
        width: 64, height: 1024, centre: SIMD2(32, 512), radius: 32, holeRadius: 0, rimRadius: 1e6
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let scene = SceneState(eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9), hazeStrength: 0.5, hazeRadius: 0.5)
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 64, height: 1024)
    try #require(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    try #require(uniforms.hazeRadius == 16)
    try #require(uniforms.haloStrength == 0)
    return (renderer, scene)
}

@MainActor
@Test func ditherSpreadsAColumnOverItsTwoNeighbouringCodeValues() throws {
    let (renderer, scene) = try ditherScene()
    let frame = try render(renderer, scene: scene, width: 64, height: 1024)

    // Every pixel of column x is d = x + 0.5 - 8 source pixels outside the edge. The column whose
    // ideal, undithered blue value lies nearest half way between two code values.
    func ideal(_ x: Int) -> Double {
        let g = 0.5 * exp(-(Double(x) + 0.5 - 8) / 16)
        return Double(SceneUniforms.encode(SceneUniforms.decode(scene.glowColour.z) * Float(g))) * 1023
    }
    func offHalfway(_ x: Int) -> Double { abs(ideal(x).truncatingRemainder(dividingBy: 1) - 0.5) }
    let column = try #require((10 ..< 64).min { offHalfway($0) < offHalfway($1) })
    let value = ideal(column)
    let fraction = value - value.rounded(.down)
    try #require(fraction >= 0.25 && fraction <= 0.75, "column \(column): ideal \(value)")

    let blues = (0 ..< frame.height).map { frame[column, $0].blue }
    let low = Int(value.rounded(.down))
    let counts = Dictionary(grouping: blues) { $0 }.mapValues(\.count)
    #expect(Set(counts.keys) == [low, low + 1], "column \(column), ideal \(value): codes \(counts)")
    let mean = Double(blues.reduce(0, +)) / Double(blues.count)
    #expect(abs(mean - value) <= 0.1, "column \(column): mean \(mean) against an ideal \(value)")

    // Fixed per pixel: the same scene gives the same frame.
    #expect(try render(renderer, scene: scene, width: 64, height: 1024) == frame)
}

@MainActor
@Test func halfFloatTargetsAreDrawnWithoutDither() throws {
    let (renderer, scene) = try ditherScene()
    let texture = try renderTexture(renderer, scene: scene, width: 64, height: 1024, pixelFormat: .rgba16Float)
    #expect(texture.pixelFormat == .rgba16Float)
}

@MainActor
@Test func farFromTheGlowBlackStaysBlack() throws {
    // The disc of glowReachesBeyondTheFieldsBorder with a halo of 3 source pixels and a haze of 12: at
    // the target's corners, some 235 source pixels from the disc, the glow is about 1e-9.
    let (renderer, field) = try smallDiscRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let scene = SceneState(
        eyeScale: 0.1, colour: colour, haloStrength: 0.3, haloRadius: 0.02, hazeStrength: 0.6, hazeRadius: 0.08
    )
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: 400, height: 300)
    let reference = ReferenceCoverage(field: field, uniforms: uniforms)
    let frame = try render(renderer, scene: scene, width: 400, height: 300)

    for (x, y) in [(0, 0), (399, 0), (0, 299), (399, 299)] {
        let k = Float(reference.brightness(x: x, y: y))
        let ideal = SceneUniforms.encode(SceneUniforms.decode(colour.z) * k) * 1023
        try #require(ideal > 0 && ideal < 0.001, "(\(x), \(y)): ideal \(ideal)")
        #expect(frame[x, y].isBlack, "(\(x), \(y)): ideal \(ideal), stored \(frame[x, y])")
    }
}

// MARK: - The warp

@Test func uniformsCarryTheWobble() {
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    var scene = SceneState(eyeScale: 0.5, colour: colour, wobbleStrength: 0.03, wobblePhases: SIMD3(0.4, 2.1, 4.0))
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96)
    // In scene units, as the warp works in them: not converted to source pixels.
    #expect(uniforms.wobbleStrength == 0.03)
    #expect(uniforms.wobblePhases == SIMD4(0.4, 2.1, 4.0, 0))

    scene.wobbleStrength = -0.02
    #expect(SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96).wobbleStrength == 0)

    let still = SceneUniforms(scene: SceneState(eyeScale: 0.5, colour: colour), geometry: geometry, width: 128, height: 96)
    #expect(still.wobbleStrength == 0)
    #expect(still.wobblePhases == .zero)
}

/// The geometry of glowMatchesTheReferenceOnThinShapes, for `spokedMask`: a hole and a core of its own.
private let spokedGlowGeometry = ArtGeometry(
    width: 240, height: 200, centre: SIMD2(120.5, 100.5), radius: 90, holeRadius: 8, rimRadius: 30
)

/// The glow of glowMatchesTheReferenceOnThinShapes, at `eyeScale`, with a wobble of `wobbleStrength`
/// scene units at `wobblePhases`.
private func spokedGlowScene(eyeScale: Float, wobbleStrength: Float, wobblePhases: SIMD3<Float>) -> SceneState {
    SceneState(
        eyeScale: eyeScale, colour: SIMD3(0.2, 0.5, 0.9),
        haloStrength: 0.3, haloRadius: 0.02, hazeStrength: 0.4, hazeRadius: 0.1, hazeReach: 0.15,
        wobbleStrength: wobbleStrength, wobblePhases: wobblePhases
    )
}

@MainActor
@Test func withoutAWobbleStrengthThePhasesChangeNothing() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // The scales of glowMatchesTheReferenceOnThinShapes: s = 0.22, 0.6, 1.13 and 2.7.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let still = spokedGlowScene(eyeScale: eyeScale, wobbleStrength: 0, wobblePhases: .zero)
        let phased = spokedGlowScene(eyeScale: eyeScale, wobbleStrength: 0, wobblePhases: SIMD3(1, 2, 3))
        let stillFrame = try render(renderer, scene: still, width: width, height: height)
        let phasedFrame = try render(renderer, scene: phased, width: width, height: height)
        #expect(phasedFrame == stillFrame, "eye scale \(eyeScale): the phases moved the picture")
    }
}

@MainActor
@Test func wobbleMatchesTheReferenceOnThinShapes() throws {
    let mask = spokedMask()
    let renderer = try makeRenderer(mask: mask, geometry: spokedGlowGeometry)
    let field = try storedField(of: mask, device: renderer.device)
    // s = 0.6, 1.13 and 2.7, as in glowMatchesTheReferenceOnThinShapes.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for phases: SIMD3<Float> in [SIMD3(0.4, 2.1, 4.0), SIMD3(3.0, 5.5, 1.2)] {
        for (eyeScale, width, height) in cases {
            let scene = spokedGlowScene(eyeScale: eyeScale, wobbleStrength: 0.03, wobblePhases: phases)
            try expectReferenceBounds(renderer, field: field, scene: scene, width: width, height: height)
        }
    }
}

@MainActor
@Test func wobbleMovesAStraightEdgeAsTheFormulaSays() throws {
    let renderer = try straightEdgeRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    // 4 source pixels at 1 / 64 scene units each, and no glow, so brightness is coverage.
    let scene = SceneState(eyeScale: 1, colour: colour, wobbleStrength: 4.0 / 64, wobblePhases: SIMD3(0.4, 2.1, 4.0))
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: 400, height: 128)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    #expect(uniforms.haloStrength == 0 && uniforms.hazeStrength == 0)
    let frame = try render(renderer, scene: scene, width: 400, height: 128)
    let warp = ReferenceWarp(uniforms: uniforms)

    /// The source position the eye is read at for drawable position x along row `row`'s centre line:
    /// drawable x is scene x (x - 200) / 64, the row's centre is scene y -(row + 0.5 - 64) / 64, and
    /// the warped position q is source (132 + 64 q.x, 32 - 64 q.y).
    func source(x: Double, row: Int) -> (x: Double, y: Double) {
        let q = warp(x: (x - 200) / 64, y: -(Double(row) + 0.5 - 64) / 64)
        return (132 + 64 * q.x, 32 - 64 * q.y)
    }

    var positions: [Double] = []
    var worst = 0.0
    var furthest = 0.0
    for row in 0 ..< frame.height {
        // Only rows whose warped positions all stay 8 source pixels inside the field's top and bottom,
        // where the field is the straight edge's alone.
        let inside = (0 ..< frame.width).allSatisfy { x in
            let y = source(x: Double(x) + 0.5, row: row).y
            return y >= 8 && y <= 56
        }
        guard inside else { continue }
        // The field is source x - 32, so the edge is where the warped position's source x is 32. The
        // warp moves a point by at most 4 pixels, so it lies between 96 and 104: bisect for it.
        var low = 90.0
        var high = 110.0
        for _ in 0 ..< 60 {
            let middle = (low + high) / 2
            if source(x: middle, row: row).x < 32 { low = middle } else { high = middle }
        }
        let predicted = (low + high) / 2
        // Counted from column 80, which is covered on every row: further left the target runs past the
        // field's left border, where the distance grows again and the eye ends a second time.
        let measured = 80 + (80 ..< frame.width).reduce(0.0) { $0 + frame.coverage(x: $1, y: row, of: colour) }
        positions.append(measured)
        worst = max(worst, abs(measured - predicted))
        furthest = max(furthest, abs(measured - 100))
    }
    try #require(!positions.isEmpty)
    let span = (positions.max() ?? 0) - (positions.min() ?? 0)
    #expect(worst <= 0.1, "edge off the formula's position by up to \(worst) px over \(positions.count) rows")
    #expect(furthest <= 4.1, "an edge \(furthest) px from x = 100")
    #expect(span >= 2, "the edge's positions span only \(span) px")
}

@MainActor
@Test func wobbleKeepsTheArea() throws {
    // The disc of hazeFadesBeyondTheRimOfTheCore, radius 30 source pixels about the centre of a
    // 256 x 256 field, drawn at s = 1 exactly with 1 / 128 scene units per source pixel, without a glow.
    let mask = hardMask(width: 256, height: 256) { x, y in
        let dx = Double(x) + 0.5 - 128
        let dy = Double(y) + 0.5 - 128
        return dx * dx + dy * dy <= 30 * 30
    }
    let geometry = ArtGeometry(
        width: 256, height: 256, centre: SIMD2(128, 128), radius: 32, holeRadius: 0, rimRadius: 30
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let still = SceneState(eyeScale: 0.25, colour: colour)
    // 2 source pixels.
    var wobbling = still
    wobbling.wobbleStrength = 2.0 / 128
    wobbling.wobblePhases = SIMD3(0.4, 2.1, 4.0)
    let uniforms = SceneUniforms(scene: wobbling, geometry: geometry, width: 256, height: 256)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)

    let stillFrame = try render(renderer, scene: still, width: 256, height: 256)
    let wobblingFrame = try render(renderer, scene: wobbling, width: 256, height: 256)
    var stillArea = 0.0
    var wobblingArea = 0.0
    var moved = 0
    for y in 0 ..< 256 {
        for x in 0 ..< 256 {
            let before = stillFrame.coverage(x: x, y: y, of: colour)
            let after = wobblingFrame.coverage(x: x, y: y, of: colour)
            stillArea += before
            wobblingArea += after
            if abs(after - before) > 0.5 { moved += 1 }
        }
    }
    #expect(abs(wobblingArea / stillArea - 1) <= 0.01, "area \(wobblingArea) against \(stillArea) without the wobble")
    #expect(moved >= 1, "no pixel's coverage changed by more than 0.5")
}

@MainActor
@Test func wobblePhasesArePeriodicAndMoveThePicture() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // s = 1.13.
    func frame(_ phases: SIMD3<Float>) throws -> Frame {
        let scene = spokedGlowScene(eyeScale: 1.017, wobbleStrength: 0.03, wobblePhases: phases)
        return try render(renderer, scene: scene, width: 240, height: 200)
    }
    let phases = SIMD3<Float>(0.4, 2.1, 4.0)
    let base = try frame(phases)
    let turned = try frame(phases + SIMD3(repeating: 2 * .pi))
    let shifted = try frame(phases + SIMD3(1, 0, 0))

    var worst = 0
    var changed = 0
    for y in 0 ..< base.height {
        for x in 0 ..< base.width {
            let a = base[x, y]
            let b = turned[x, y]
            worst = max(worst, abs(a.red - b.red), abs(a.green - b.green), abs(a.blue - b.blue), abs(a.alpha - b.alpha))
            if abs(shifted[x, y].blue - a.blue) > 8 { changed += 1 }
        }
    }
    #expect(worst <= 1, "a full turn of every phase changed a channel by \(worst) code values")
    #expect(changed >= 100, "a phase moved by 1 changed only \(changed) pixels by more than 8 code values")
}

@MainActor
@Test func glowAndHoleFollowTheWarp() throws {
    // The ring with a hole and a gap of noGlowWithinTheHole: covered between 20 and 45 source pixels
    // from the centre of a 128 x 128 field, with a gap 6 source pixels wide to the right of the centre.
    // s = 1 on a 128 x 128 target and 2.5 on a 320 x 320 one.
    let mask = hardMask(width: 128, height: 128) { x, y in
        let dx = Double(x) + 0.5 - 64
        let dy = Double(y) + 0.5 - 64
        let distance = (dx * dx + dy * dy).squareRoot()
        let inGap = dx > 0 && abs(dy) < 3
        return distance > 20 && distance < 45 && !inGap
    }
    let geometry = ArtGeometry(
        width: 128, height: 128, centre: SIMD2(64, 64), radius: 64, holeRadius: 20, rimRadius: 1e6
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    // Its halo of 4 source pixels and haze of 30, and a wobble of 3 source pixels.
    let scene = SceneState(
        eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9),
        haloStrength: 0.3, haloRadius: 4.0 / 64, hazeStrength: 0.4, hazeRadius: 30.0 / 64,
        wobbleStrength: 3.0 / 64, wobblePhases: SIMD3(0.4, 2.1, 4.0)
    )
    for (s, size) in [(1.0, 128), (2.5, 320)] {
        let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: size, height: size)
        #expect(Double(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel) == s)
        try expectReferenceBounds(renderer, field: field, scene: scene, width: size, height: size)
    }
}

// MARK: - Rings

@Test func uniformsCarryTheRings() {
    var scene = SceneState(
        eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9),
        ringRadii: SIMD4(0.1, 0.2, 0.3, 0.4), ringStrengths: SIMD4(0.01, -0.02, 0.04, 0.2), ringWidth: 0.08
    )
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96)
    // In scene units, as the warp works in them. A negative strength is none, and none is above half
    // the width.
    #expect(uniforms.ringRadii == SIMD4(0.1, 0.2, 0.3, 0.4))
    #expect(uniforms.ringWidth == 0.08)
    #expect(uniforms.ringStrengths == SIMD4(0.01, 0, 0.04, 0.04))

    scene.ringWidth = 0
    let thin = SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96)
    #expect(thin.ringWidth == 1e-6)
    #expect((0 ..< 4).allSatisfy { thin.ringStrengths[$0] <= 0.5e-6 }, "\(thin.ringStrengths)")
}

/// The scene of spokedGlowScene with rings at `radii` of `strengths`, `width` wide.
private func spokedRingScene(
    eyeScale: Float,
    radii: SIMD4<Float>,
    strengths: SIMD4<Float>,
    width: Float = 0.07,
    wobbleStrength: Float = 0,
    wobblePhases: SIMD3<Float> = .zero
) -> SceneState {
    var scene = spokedGlowScene(eyeScale: eyeScale, wobbleStrength: wobbleStrength, wobblePhases: wobblePhases)
    scene.ringRadii = radii
    scene.ringStrengths = strengths
    scene.ringWidth = width
    return scene
}

@MainActor
@Test func withoutRingStrengthsTheRadiiChangeNothing() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // The scales of glowMatchesTheReferenceOnThinShapes: s = 0.22, 0.6, 1.13 and 2.7.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let still = spokedRingScene(eyeScale: eyeScale, radii: .zero, strengths: .zero)
        let placed = spokedRingScene(eyeScale: eyeScale, radii: SIMD4(0.2, 0.4, 0.6, 0.8), strengths: .zero)
        let stillFrame = try render(renderer, scene: still, width: width, height: height)
        let placedFrame = try render(renderer, scene: placed, width: width, height: height)
        #expect(placedFrame == stillFrame, "eye scale \(eyeScale): the radii moved the picture")
    }
}

@MainActor
@Test func ringsMatchTheReferenceOnThinShapes() throws {
    let mask = spokedMask()
    let renderer = try makeRenderer(mask: mask, geometry: spokedGlowGeometry)
    let field = try storedField(of: mask, device: renderer.device)
    // s = 0.6, 1.13 and 2.7, as in glowMatchesTheReferenceOnThinShapes.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    let radii = SIMD4<Float>(0.15, 0.35, 0.6, 0.85)
    let strengths = SIMD4<Float>(0.03, 0.025, 0.02, 0.015)
    // The rings alone, then with the wobble as well.
    for wobbleStrength: Float in [0, 0.02] {
        for (eyeScale, width, height) in cases {
            let scene = spokedRingScene(
                eyeScale: eyeScale, radii: radii, strengths: strengths,
                wobbleStrength: wobbleStrength, wobblePhases: SIMD3(0.4, 2.1, 4.0)
            )
            try expectReferenceBounds(renderer, field: field, scene: scene, width: width, height: height)
        }
    }
}

/// The disc of wobbleKeepsTheArea: radius 30 source pixels about the centre of a 256 x 256 field,
/// drawn at s = 1 exactly with 1 / 128 scene units per source pixel on a 256 x 256 target.
@MainActor
private func discRenderer() throws -> Renderer {
    let mask = hardMask(width: 256, height: 256) { x, y in
        let dx = Double(x) + 0.5 - 128
        let dy = Double(y) + 0.5 - 128
        return dx * dx + dy * dy <= 30 * 30
    }
    let geometry = ArtGeometry(
        width: 256, height: 256, centre: SIMD2(128, 128), radius: 32, holeRadius: 0, rimRadius: 30
    )
    return try makeRenderer(mask: mask, geometry: geometry)
}

@MainActor
@Test func ringMovesADiscsEdgeAsTheFormulaSays() throws {
    let renderer = try discRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let still = SceneState(eyeScale: 0.25, colour: colour)
    var ringed = still
    ringed.ringRadii = SIMD4(0.25, 0, 0, 0)
    ringed.ringStrengths = SIMD4(0.03, 0, 0, 0)
    ringed.ringWidth = 0.07
    let uniforms = SceneUniforms(scene: ringed, geometry: renderer.geometry, width: 256, height: 256)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)

    /// The radius of the eye's coverage, as a disc of the same area, in pixels.
    func radius(_ frame: Frame) -> Double {
        var area = 0.0
        for y in 0 ..< frame.height {
            for x in 0 ..< frame.width {
                area += frame.coverage(x: x, y: y, of: colour)
            }
        }
        return (area / .pi).squareRoot()
    }
    let measured = try radius(render(renderer, scene: ringed, width: 256, height: 256))
        - radius(render(renderer, scene: still, width: 256, height: 256))

    // The edge is drawn where the radius read at is the disc's, 30 / 128 scene units: bisect for the r
    // with r - 0.03 exp(-((r - 0.25) / 0.07)^2) = 30 / 128, which grows with r.
    func read(_ r: Double) -> Double {
        let x = (r - 0.25) / 0.07
        return r - 0.03 * exp(-x * x)
    }
    var low = 30.0 / 128
    var high = 30.0 / 128 + 0.05
    for _ in 0 ..< 60 {
        let middle = (low + high) / 2
        if read(middle) < 30.0 / 128 { low = middle } else { high = middle }
    }
    let predicted = 128 * (low + high) / 2 - 30
    #expect(abs(measured - predicted) <= 0.1, "grew by \(measured) px against \(predicted)")
    #expect(measured >= 3, "grew by only \(measured) px")
}

@MainActor
@Test func farFromARingNothingMoves() throws {
    let renderer = try discRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let still = SceneState(eyeScale: 0.25, colour: colour)
    var ringed = still
    ringed.ringRadii = SIMD4(0.7, 0, 0, 0)
    ringed.ringStrengths = SIMD4(0.03, 0, 0, 0)
    ringed.ringWidth = 0.07
    let stillFrame = try render(renderer, scene: still, width: 256, height: 256)
    let ringedFrame = try render(renderer, scene: ringed, width: 256, height: 256)
    var worst = 0
    for y in 0 ..< 256 {
        for x in 0 ..< 256 {
            let a = stillFrame[x, y]
            let b = ringedFrame[x, y]
            worst = max(worst, abs(a.red - b.red), abs(a.green - b.green), abs(a.blue - b.blue), abs(a.alpha - b.alpha))
        }
    }
    #expect(worst <= 1, "a ring at 0.7 changed a channel by \(worst) code values")
}

@MainActor
@Test func aRingAtTheCentreIsSafe() throws {
    // The ring with a hole and a gap of noGlowWithinTheHole, with its halo and haze, at s = 1 exactly.
    let mask = hardMask(width: 128, height: 128) { x, y in
        let dx = Double(x) + 0.5 - 64
        let dy = Double(y) + 0.5 - 64
        let distance = (dx * dx + dy * dy).squareRoot()
        let inGap = dx > 0 && abs(dy) < 3
        return distance > 20 && distance < 45 && !inGap
    }
    let geometry = ArtGeometry(
        width: 128, height: 128, centre: SIMD2(64, 64), radius: 64, holeRadius: 20, rimRadius: 1e6
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    // One ring at the centre: near it the radius read at would go below 0, and is held at 0.
    let scene = SceneState(
        eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9),
        haloStrength: 0.3, haloRadius: 4.0 / 64, hazeStrength: 0.4, hazeRadius: 30.0 / 64,
        ringRadii: .zero, ringStrengths: SIMD4(0.035, 0, 0, 0), ringWidth: 0.07
    )
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 128)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    #expect(uniforms.ringStrengths.x == 0.035)
    let (frame, _) = try expectReferenceBounds(renderer, field: field, scene: scene, width: 128, height: 128)
    for (x, y) in [(63, 63), (64, 63), (63, 64), (64, 64)] {
        #expect(frame[x, y].isBlack, "(\(x), \(y)): \(frame[x, y])")
    }
}

// MARK: - Bulge

@Test func uniformsCarryTheBulge() {
    var scene = SceneState(eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9), bulge: 0.25, bulgeRadius: 0.4)
    func uniforms() -> SceneUniforms { SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96) }
    // In scene units, as the warp works in them.
    #expect(uniforms().bulge == 0.25)
    #expect(uniforms().bulgeRadius == 0.4)
    // The bulge is held between 0 and 1, and the radius above 0.
    scene.bulge = -0.1
    #expect(uniforms().bulge == 0)
    scene.bulge = 1.7
    #expect(uniforms().bulge == 1)
    scene.bulgeRadius = 0
    #expect(uniforms().bulgeRadius == 1e-6)
}

@MainActor
@Test func withoutABulgeItsRadiusChangesNothing() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // The scales of glowMatchesTheReferenceOnThinShapes: s = 0.22, 0.6, 1.13 and 2.7.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let still = spokedGlowScene(eyeScale: eyeScale, wobbleStrength: 0, wobblePhases: .zero)
        var wider = still
        wider.bulgeRadius = 0.5
        let stillFrame = try render(renderer, scene: still, width: width, height: height)
        let widerFrame = try render(renderer, scene: wider, width: width, height: height)
        #expect(widerFrame == stillFrame, "eye scale \(eyeScale): the bulge's radius moved the picture")
    }
}

@MainActor
@Test func bulgeMatchesTheReferenceOnThinShapes() throws {
    let mask = spokedMask()
    let renderer = try makeRenderer(mask: mask, geometry: spokedGlowGeometry)
    let field = try storedField(of: mask, device: renderer.device)
    // s = 0.6, 1.13 and 2.7, as in glowMatchesTheReferenceOnThinShapes.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        // The bulge alone.
        var bulged = spokedGlowScene(eyeScale: eyeScale, wobbleStrength: 0, wobblePhases: .zero)
        bulged.bulge = 0.3
        bulged.bulgeRadius = 0.3
        try expectReferenceBounds(renderer, field: field, scene: bulged, width: width, height: height)

        // Everything at once: the bulge, the rings of ringsMatchTheReferenceOnThinShapes and the wobble.
        var everything = spokedRingScene(
            eyeScale: eyeScale,
            radii: SIMD4(0.15, 0.35, 0.6, 0.85),
            strengths: SIMD4(0.03, 0.025, 0.02, 0.015),
            wobbleStrength: 0.02,
            wobblePhases: SIMD3(0.4, 2.1, 4.0)
        )
        everything.bulge = 0.2
        everything.bulgeRadius = 0.3
        try expectReferenceBounds(renderer, field: field, scene: everything, width: width, height: height)
    }
}

@MainActor
@Test func bulgeMovesADiscsEdgeAsTheFormulaSays() throws {
    let renderer = try discRenderer()
    let colour = SIMD3<Float>(0.2, 0.5, 0.9)
    let still = SceneState(eyeScale: 0.25, colour: colour)
    var bulged = still
    bulged.bulge = 0.25
    bulged.bulgeRadius = 0.3
    let uniforms = SceneUniforms(scene: bulged, geometry: renderer.geometry, width: 256, height: 256)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)

    /// The radius of the eye's coverage, as a disc of the same area, in pixels.
    func radius(_ frame: Frame) -> Double {
        var area = 0.0
        for y in 0 ..< frame.height {
            for x in 0 ..< frame.width {
                area += frame.coverage(x: x, y: y, of: colour)
            }
        }
        return (area / .pi).squareRoot()
    }
    let measured = try radius(render(renderer, scene: bulged, width: 256, height: 256))
        - radius(render(renderer, scene: still, width: 256, height: 256))

    // The edge is drawn where the radius read at is the disc's, 30 / 128 scene units: bisect for the r
    // with r / (1 + 0.25 exp(-(r / 0.3)^2)) = 30 / 128, which grows with r.
    func read(_ r: Double) -> Double {
        let x = r / 0.3
        return r / (1 + 0.25 * exp(-x * x))
    }
    var low = 30.0 / 128
    var high = 30.0 / 128 * 1.25
    for _ in 0 ..< 60 {
        let middle = (low + high) / 2
        if read(middle) < 30.0 / 128 { low = middle } else { high = middle }
    }
    let predicted = 128 * (low + high) / 2 - 30
    #expect(abs(measured - predicted) <= 0.1, "grew by \(measured) px against \(predicted)")
    #expect(measured >= 3, "grew by only \(measured) px")
}

@MainActor
@Test func theHoleGrowsWithTheBulgeAndStaysBlack() throws {
    // The ring with a hole and a gap of noGlowWithinTheHole, with its halo and haze, at s = 1 exactly
    // and 1 / 64 scene units per source pixel.
    let mask = hardMask(width: 128, height: 128) { x, y in
        let dx = Double(x) + 0.5 - 64
        let dy = Double(y) + 0.5 - 64
        let distance = (dx * dx + dy * dy).squareRoot()
        let inGap = dx > 0 && abs(dy) < 3
        return distance > 20 && distance < 45 && !inGap
    }
    let geometry = ArtGeometry(
        width: 128, height: 128, centre: SIMD2(64, 64), radius: 64, holeRadius: 20, rimRadius: 1e6
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    let still = SceneState(
        eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9),
        haloStrength: 0.3, haloRadius: 4.0 / 64, hazeStrength: 0.4, hazeRadius: 30.0 / 64
    )
    var bulged = still
    bulged.bulge = 0.6
    bulged.bulgeRadius = 0.3
    let uniforms = SceneUniforms(scene: bulged, geometry: geometry, width: 128, height: 128)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    let (frame, _) = try expectReferenceBounds(renderer, field: field, scene: bulged, width: 128, height: 128)

    // The pixel centred 21.5 pixels left of the centre, on the row just below the centre line: just
    // inside the ring without the bulge, and inside the grown hole with it.
    let (x, y) = (42, 64)
    let stillFrame = try render(renderer, scene: still, width: 128, height: 128)
    let coverage = stillFrame.coverage(x: x, y: y, of: still.colour)
    #expect(coverage >= 0.99, "without the bulge: coverage \(coverage)")
    #expect(frame[x, y].isBlack, "with the bulge: \(frame[x, y])")
}

// MARK: - Rays

@Test func uniformsCarryTheRays() {
    var scene = SceneState(
        eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9), rayStrength: 0.4, rayLength: 0.5, rayOnset: 0.05
    )
    func uniforms() -> SceneUniforms { SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96) }
    // The strength as it is, the length in scene units, the unit the ray pass steps in on the screen,
    // and the onset in source pixels of 0.0125 units, to within a float's rounding.
    #expect(uniforms().unitsPerSourcePixel == 0.0125)
    #expect(uniforms().rayStrength == 0.4)
    #expect(uniforms().rayLength == 0.5)
    #expect(abs(uniforms().rayOnset - 4) <= 1e-6 * 4, "\(uniforms().rayOnset)")
    // A negative value of each is none.
    scene.rayStrength = -0.4
    scene.rayLength = -0.5
    scene.rayOnset = -0.05
    #expect(uniforms().rayStrength == 0)
    #expect(uniforms().rayLength == 0)
    #expect(uniforms().rayOnset == 0)
}

/// The scene of spokedGlowScene with rays of `rayStrength`, `rayLength` and `rayOnset`.
private func spokedRayScene(eyeScale: Float, rayStrength: Float, rayLength: Float, rayOnset: Float = 0) -> SceneState {
    var scene = spokedGlowScene(eyeScale: eyeScale, wobbleStrength: 0, wobblePhases: .zero)
    scene.rayStrength = rayStrength
    scene.rayLength = rayLength
    scene.rayOnset = rayOnset
    return scene
}

/// The largest differences between the rendered and the reference brightness, as worstDifferences
/// measures them, for `scene` drawn at `width` x `height`, with the bounds for rays checked: within
/// 0.01 where the reference has no coverage at all, and within 0.03 elsewhere.
@MainActor
@discardableResult
private func expectRayBounds(
    _ renderer: Renderer,
    field: StoredField,
    scene: SceneState,
    width: Int,
    height: Int,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> (frame: Frame, reference: ReferenceCoverage) {
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: width, height: height)
    let s = uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel
    let frame = try render(renderer, scene: scene, width: width, height: height)
    let reference = ReferenceCoverage(field: field, uniforms: uniforms, sparks: scene.sparks)
    let worst = worstDifferences(frame, from: reference, colour: scene.colour)
    #expect(
        worst.uncovered <= 0.01,
        "s = \(s): off the reference by up to \(worst.uncovered) where it has no coverage",
        sourceLocation: sourceLocation
    )
    #expect(
        worst.covered <= 0.03,
        "s = \(s): off the reference by up to \(worst.covered) elsewhere",
        sourceLocation: sourceLocation
    )
    return (frame, reference)
}

@MainActor
@Test func withoutARayStrengthOrLengthThereAreNoRays() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // The scales of glowMatchesTheReferenceOnThinShapes: s = 0.22, 0.6, 1.13 and 2.7.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let plain = spokedGlowScene(eyeScale: eyeScale, wobbleStrength: 0, wobblePhases: .zero)
        let plainFrame = try render(renderer, scene: plain, width: width, height: height)
        let noStrength = spokedRayScene(eyeScale: eyeScale, rayStrength: 0, rayLength: 0.5)
        #expect(try render(renderer, scene: noStrength, width: width, height: height) == plainFrame, "eye scale \(eyeScale)")
        let noLength = spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0)
        #expect(try render(renderer, scene: noLength, width: width, height: height) == plainFrame, "eye scale \(eyeScale)")
    }
    // Neither pass was drawn, so no textures were made for them.
    #expect(renderer.rayTargetSizeCount == 0)
}

@MainActor
@Test func raysMatchTheReferenceOnThinShapes() throws {
    let mask = spokedMask()
    let renderer = try makeRenderer(mask: mask, geometry: spokedGlowGeometry)
    let field = try storedField(of: mask, device: renderer.device)
    // s = 0.6, 1.13 and 2.7, as in glowMatchesTheReferenceOnThinShapes.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        // The rays over the glow.
        let rays = spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
        try expectRayBounds(renderer, field: field, scene: rays, width: width, height: height)

        // With the warp of bulgeMatchesTheReferenceOnThinShapes as well: the bulge, the rings and the
        // wobble.
        var warped = rays
        warped.bulge = 0.2
        warped.bulgeRadius = 0.3
        warped.ringRadii = SIMD4(0.15, 0.35, 0.6, 0.85)
        warped.ringStrengths = SIMD4(0.03, 0.025, 0.02, 0.015)
        warped.ringWidth = 0.07
        warped.wobbleStrength = 0.02
        warped.wobblePhases = SIMD3(0.4, 2.1, 4.0)
        try expectRayBounds(renderer, field: field, scene: warped, width: width, height: height)
    }
}

@MainActor
@Test func aBeamBeyondABarFollowsTheFormula() throws {
    // A hard-edged bar of source pixels whose centres lie 10 to 110 right of the centre (150, 32) and
    // within 4 of it vertically, so it covers source x from 160 to 260 and y from 28 to 36, in a
    // 320 x 64 field. A 400 x 64 target makes a scene unit 32 pixels, and an eye scale of 1 over a
    // radius of 32 makes s = 1 exactly, with 1 / 32 scene units per source pixel; drawable positions
    // are source positions moved 50 right, so the bar ends at drawable x = 310. No hole and no core,
    // so the only light is the bar's own, and no glow.
    let mask = hardMask(width: 320, height: 64) { x, y in
        let dx = Double(x) + 0.5 - 150
        let dy = Double(y) + 0.5 - 32
        return dx > 10 && dx < 110 && abs(dy) < 4
    }
    let geometry = ArtGeometry(width: 320, height: 64, centre: SIMD2(150, 32), radius: 32, holeRadius: 0, rimRadius: 0)
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    // A length of 40 source pixels.
    var scene = SceneState(eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9), rayStrength: 1, rayLength: 40.0 / 32)
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: 400, height: 64)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    #expect(uniforms.rayLength / uniforms.unitsPerSourcePixel == 40)
    let frame = try render(renderer, scene: scene, width: 400, height: 64)

    // Along row 32, just below the centre line: pixel x's centre is t = x + 0.5 - 310 beyond the end.
    // Light of 0.5 all along the line from t - 40 to the end, fading over 40, gathers
    // (2 / 40) * the integral of 0.5 (1 - l / 40) for l from t to 40, which is (40 - t)^2 / (2 * 40^2).
    let y = 32
    func level(_ x: Int) -> Double { frame.glowLevel(x: x, y: y, of: scene.glowColour) }
    func beam(_ t: Double) -> Double { (40 - t) * (40 - t) / (2 * 40 * 40) }
    for t in [2, 10, 20, 30] {
        let x = 310 + t
        let along = Double(x) + 0.5 - 310
        #expect(abs(level(x) - beam(along)) <= 0.03, "\(along) px beyond the end: \(level(x)) against \(beam(along))")
    }
    var worstRise = 0.0
    for x in 310 ..< frame.width - 1 {
        worstRise = max(worstRise, level(x + 1) - level(x))
    }
    #expect(worstRise <= 0.01, "the beam rises by up to \(worstRise) moving away from the end")
    // More than 44 pixels beyond the end, beyond the beam's length and the filtering's reach, black.
    let beyond = (354 ..< frame.width).filter { !frame[$0, y].isBlack }
    #expect(beyond.isEmpty, "pixels \(beyond) more than 44 px beyond the end are not black")
    // 20 pixels beyond the end and 12 rows down, the line to the centre misses the bar.
    #expect(frame[330, 44].isBlack, "\(frame[330, 44])")

    // With an onset of 10 source pixels, the beam builds up away from the bar's end.
    scene.rayOnset = 10.0 / 32
    #expect(SceneUniforms(scene: scene, geometry: geometry, width: 400, height: 64).rayOnset == 10)
    let onsetFrame = try render(renderer, scene: scene, width: 400, height: 64)
    let along = 10.5
    let measured = onsetFrame.glowLevel(x: 320, y: y, of: scene.glowColour)
    let expected = beam(along) * (1 - exp(-along / 10))
    #expect(abs(measured - expected) <= 0.03, "with the onset, \(along) px beyond the end: \(measured) against \(expected)")
}

@MainActor
@Test func theHoleStaysBlackUnderTheRays() throws {
    // The ring with a hole and a gap of noGlowWithinTheHole, with a core of 40 source pixels, its halo
    // and haze, and rays: s = 1 on a 128 x 128 target and 2.5 on a 320 x 320 one.
    let mask = hardMask(width: 128, height: 128) { x, y in
        let dx = Double(x) + 0.5 - 64
        let dy = Double(y) + 0.5 - 64
        let distance = (dx * dx + dy * dy).squareRoot()
        let inGap = dx > 0 && abs(dy) < 3
        return distance > 20 && distance < 45 && !inGap
    }
    let geometry = ArtGeometry(
        width: 128, height: 128, centre: SIMD2(64, 64), radius: 64, holeRadius: 20, rimRadius: 40
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    let scene = SceneState(
        eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9),
        haloStrength: 0.3, haloRadius: 4.0 / 64, hazeStrength: 0.4, hazeRadius: 30.0 / 64,
        rayStrength: 0.5, rayLength: 0.5
    )
    for (s, size) in [(1.0, 128), (2.5, 320)] {
        let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: size, height: size)
        #expect(Double(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel) == s)
        let (frame, _) = try expectRayBounds(renderer, field: field, scene: scene, width: size, height: size)

        let centre = Double(size) / 2
        var inHole = 0
        var notBlack = 0
        for y in 0 ..< size {
            for x in 0 ..< size {
                let dx = Double(x) + 0.5 - centre
                let dy = Double(y) + 0.5 - centre
                guard (dx * dx + dy * dy).squareRoot() <= 18 * s else { continue }
                inHole += 1
                if !frame[x, y].isBlack { notBlack += 1 }
            }
        }
        #expect(inHole > 0)
        #expect(notBlack == 0, "s = \(s): \(notBlack) of \(inHole) pixels within 18 source pixels are not black")
    }
}

@MainActor
@Test func aStillSceneWithRaysIsStill() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // s = 1.13: the jitter is fixed per pixel, so the same scene gives the same frame.
    let scene = spokedRayScene(eyeScale: 1.017, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
    let first = try render(renderer, scene: scene, width: 240, height: 200)
    let second = try render(renderer, scene: scene, width: 240, height: 200)
    #expect(first == second)
}

@MainActor
@Test func rayTexturesAreKeptPerTargetSize() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    let scene = spokedRayScene(eyeScale: 1.017, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
    // Six sizes, odd and even: the first two are dropped as the last two arrive.
    let sizes = [(240, 200), (161, 121), (300, 256), (200, 240), (99, 77), (128, 96)]
    var frames: [Frame] = []
    for (width, height) in sizes {
        frames.append(try render(renderer, scene: scene, width: width, height: height))
    }
    #expect(renderer.rayTargetSizeCount == 4)

    // Each size drawn again, held or remade, gives what a fresh renderer draws, and what the first
    // drawing gave.
    let fresh = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    for (index, (width, height)) in sizes.enumerated().reversed() {
        let again = try render(renderer, scene: scene, width: width, height: height)
        #expect(again == frames[index], "\(width) x \(height) drawn again")
        #expect(try render(fresh, scene: scene, width: width, height: height) == again, "\(width) x \(height)")
    }
    #expect(renderer.rayTargetSizeCount == 4)
}

// MARK: - The rays' shimmer

@Test func uniformsCarryTheShimmer() {
    var scene = SceneState(
        eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9), rayStrength: 0.4, rayShimmer: 0.4, rayShimmerPhase: 2.5
    )
    func uniforms() -> SceneUniforms { SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96) }
    // The depth and the phase as they are.
    #expect(uniforms().rayShimmer == 0.4)
    #expect(uniforms().rayShimmerPhase == 2.5)
    // The depth is held between 0 and 1.
    scene.rayShimmer = -0.2
    #expect(uniforms().rayShimmer == 0)
    scene.rayShimmer = 3
    #expect(uniforms().rayShimmer == 1)
}

/// `scene` with its rays shimmering to a depth of `depth` at `phase`, in radians.
private func shimmering(_ scene: SceneState, depth: Float, phase: Float) -> SceneState {
    var scene = scene
    scene.rayShimmer = depth
    scene.rayShimmerPhase = phase
    return scene
}

@MainActor
@Test func withoutAShimmerDepthThePhaseChangesNothing() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // The cases of raysMatchTheReferenceOnThinShapes: s = 0.6, 1.13 and 2.7.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let rays = spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
        let phased = shimmering(rays, depth: 0, phase: 1.3)
        let raysFrame = try render(renderer, scene: rays, width: width, height: height)
        let phasedFrame = try render(renderer, scene: phased, width: width, height: height)
        #expect(phasedFrame == raysFrame, "eye scale \(eyeScale): the phase changed the rays")
    }
}

@MainActor
@Test func shimmerMatchesTheReferenceOnThinShapes() throws {
    let mask = spokedMask()
    let renderer = try makeRenderer(mask: mask, geometry: spokedGlowGeometry)
    let field = try storedField(of: mask, device: renderer.device)
    // s = 0.6, 1.13 and 2.7, as in raysMatchTheReferenceOnThinShapes.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        // The rays of raysMatchTheReferenceOnThinShapes, shimmering.
        let rays = shimmering(
            spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02),
            depth: 0.6, phase: 1.1
        )
        try expectRayBounds(renderer, field: field, scene: rays, width: width, height: height)

        // With the warp of raysMatchTheReferenceOnThinShapes as well.
        var warped = rays
        warped.bulge = 0.2
        warped.bulgeRadius = 0.3
        warped.ringRadii = SIMD4(0.15, 0.35, 0.6, 0.85)
        warped.ringStrengths = SIMD4(0.03, 0.025, 0.02, 0.015)
        warped.ringWidth = 0.07
        warped.wobbleStrength = 0.02
        warped.wobblePhases = SIMD3(0.4, 2.1, 4.0)
        try expectRayBounds(renderer, field: field, scene: warped, width: width, height: height)
    }
}

@MainActor
@Test func shimmerBrightensAndDimsTheRaysByAngle() throws {
    let mask = spokedMask()
    let renderer = try makeRenderer(mask: mask, geometry: spokedGlowGeometry)
    let field = try storedField(of: mask, device: renderer.device)
    // s = 128 * 0.9 / 90 = 1.28: the shape's disc has a radius of 0.3 scene units, so the rays, 0.6
    // long, carry its light all round to the checked pixels, 0.4 units or more from the centre. Three
    // frames: P without rays, A with rays and B with them shimmering.
    let (width, height) = (300, 256)
    let plain = spokedGlowScene(eyeScale: 0.9, wobbleStrength: 0, wobblePhases: .zero)
    let rays = spokedRayScene(eyeScale: 0.9, rayStrength: 0.7, rayLength: 0.6)
    let shimmer = shimmering(rays, depth: 0.5, phase: 0)
    let p = try render(renderer, scene: plain, width: width, height: height)
    let a = try render(renderer, scene: rays, width: width, height: height)
    let b = try render(renderer, scene: shimmer, width: width, height: height)
    let uniforms = SceneUniforms(scene: plain, geometry: spokedGlowGeometry, width: width, height: height)
    let reference = ReferenceCoverage(field: field, uniforms: uniforms)
    let pixelsPerUnit = Double(uniforms.pixelsPerUnit)

    var brighter = 0
    var dimmer = 0
    var notBrighter = 0
    var notDimmer = 0
    var brightestA = 0.0
    for y in 0 ..< height {
        for x in 0 ..< width {
            let dx = (Double(x) + 0.5 - 0.5 * Double(width)) / pixelsPerUnit
            let dy = (Double(y) + 0.5 - 0.5 * Double(height)) / pixelsPerUnit
            guard reference[x, y] == 0,
                  (dx * dx + dy * dy).squareRoot() >= 0.4,
                  a[x, y].blue >= p[x, y].blue + 20
            else { continue }
            // The angle anticlockwise from +x, with y up.
            let theta = atan2(-dy, dx)
            let f = 1 + 0.5 * (0.6 * sin(5 * theta) + 0.4 * sin(8 * theta))
            if f >= 1.25 {
                brighter += 1
                if b[x, y].blue <= a[x, y].blue { notBrighter += 1 }
            } else if f <= 0.75 {
                dimmer += 1
                if b[x, y].blue >= a[x, y].blue { notDimmer += 1 }
            } else {
                continue
            }
            brightestA = max(brightestA, Double(SceneUniforms.decode(Float(a[x, y].blue) / 1023)))
        }
    }
    #expect(brighter >= 50, "only \(brighter) pixels checked where the shimmer brightens")
    #expect(dimmer >= 50, "only \(dimmer) pixels checked where the shimmer dims")
    #expect(notBrighter == 0, "\(notBrighter) of \(brighter) pixels not brightened")
    #expect(notDimmer == 0, "\(notDimmer) of \(dimmer) pixels not dimmed")
    // The glow's blue is its largest channel, so A is below the shoulder's knee where it is checked.
    #expect(brightestA < 0.8, "A reaches \(brightestA) in linear light where it is checked")
}

@MainActor
@Test func aStillSceneWithShimmerIsStill() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // s = 1.13.
    let rays = spokedRayScene(eyeScale: 1.017, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
    let scene = shimmering(rays, depth: 0.6, phase: 0)
    let first = try render(renderer, scene: scene, width: 240, height: 200)
    let second = try render(renderer, scene: scene, width: 240, height: 200)
    #expect(first == second)
    let moved = try render(renderer, scene: shimmering(rays, depth: 0.6, phase: 1.0), width: 240, height: 200)
    #expect(moved != first)
}

// MARK: - Sparks

@Test func uniformsCarryTheSparks() {
    let spark = Spark(head: SIMD2(0.3, 0.2), tail: SIMD2(0.3, 0.2), size: 0.01, brightness: 1)
    var scene = SceneState(eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9), sparks: [spark], sparkStrength: 2)
    func uniforms() -> SceneUniforms { SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96) }
    #expect(uniforms().sparkStrength == 2)
    // Without sparks the strength is carried as none.
    scene.sparks = []
    #expect(uniforms().sparkStrength == 0)
    // A negative strength is none.
    scene.sparks = [spark]
    scene.sparkStrength = -1
    #expect(uniforms().sparkStrength == 0)
}

/// The sparks of `ParticleSystem(seed:)` after a burst of `burst` and `steps` steps of 1/60 s at
/// `flowSpeed` and `emissionRate`.
private func simulatedSparks(seed: UInt64, burst: Int, steps: Int, flowSpeed: Float, emissionRate: Float) -> [Spark] {
    var system = ParticleSystem(seed: seed)
    system.burst(burst)
    for _ in 0 ..< steps {
        system.advance(by: 1.0 / 60, flowSpeed: flowSpeed, emissionRate: emissionRate)
    }
    return system.sparks()
}

@MainActor
@Test func withoutSparksOrASparkStrengthThereAreNoSparks() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    let sparks = simulatedSparks(seed: 7, burst: 300, steps: 40, flowSpeed: 0.6, emissionRate: 300)
    #expect(!sparks.isEmpty)
    // The scales of glowMatchesTheReferenceOnThinShapes: s = 0.22, 0.6, 1.13 and 2.7.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let plain = spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
        #expect(plain.sparks.isEmpty && plain.sparkStrength == 0)
        let plainFrame = try render(renderer, scene: plain, width: width, height: height)
        var noSparks = plain
        noSparks.sparkStrength = 1.5
        #expect(try render(renderer, scene: noSparks, width: width, height: height) == plainFrame, "eye scale \(eyeScale)")
        var noStrength = plain
        noStrength.sparks = sparks
        noStrength.sparkStrength = 0
        #expect(try render(renderer, scene: noStrength, width: width, height: height) == plainFrame, "eye scale \(eyeScale)")
    }
    // The pass was never drawn, so nothing was made for it.
    #expect(renderer.sparkTargetSizeCount == 0)
    #expect(renderer.sparkBufferCount == 0)
}

/// A renderer for the sparks on their own: a 200 x 200 field holding only a disc of radius 3 source
/// pixels about its centre, (100, 100), with a radius of 100 source pixels, no hole and no core. On a
/// 200 x 200 target at an eye scale of 1, a scene unit is 100 pixels and so is the radius: s = 1, and
/// drawable positions are source positions.
@MainActor
private func sparkRenderer() throws -> Renderer {
    let mask = hardMask(width: 200, height: 200) { x, y in
        let dx = Double(x) + 0.5 - 100
        let dy = Double(y) + 0.5 - 100
        return dx * dx + dy * dy <= 9
    }
    let geometry = ArtGeometry(width: 200, height: 200, centre: SIMD2(100, 100), radius: 100, holeRadius: 0, rimRadius: 0)
    return try makeRenderer(mask: mask, geometry: geometry)
}

/// The scene of `sparkRenderer`: no glow and no rays, only `sparks`, at a strength of 1.
private func sparkScene(_ sparks: [Spark]) -> SceneState {
    SceneState(eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9), sparks: sparks, sparkStrength: 1)
}

/// A spark's light `d` pixels from its segment, at a brightness of `b` and a sigma of `sigma` pixels.
private func sparkLevel(_ d: Double, brightness b: Double, sigma: Double) -> Double {
    b * max(exp(-(d / sigma) * (d / sigma)) - exp(-9), 0) / (1 - exp(-9))
}

/// Counts the pixels of `frame` whose centres are more than `reach` pixels from `centre` and more than
/// 10 from the target's centre, and those of them that are not black.
private func notBlackBeyond(_ reach: Double, of centre: SIMD2<Double>, in frame: Frame) -> (checked: Int, notBlack: Int) {
    var checked = 0
    var notBlack = 0
    let middle = SIMD2(Double(frame.width), Double(frame.height)) / 2
    for y in 0 ..< frame.height {
        for x in 0 ..< frame.width {
            let pixel = SIMD2(Double(x) + 0.5, Double(y) + 0.5)
            let fromSpark = pixel - centre
            let fromMiddle = pixel - middle
            guard (fromSpark * fromSpark).sum().squareRoot() > reach,
                  (fromMiddle * fromMiddle).sum().squareRoot() > 10 else { continue }
            checked += 1
            if !frame[x, y].isBlack { notBlack += 1 }
        }
    }
    return (checked, notBlack)
}

@MainActor
@Test func aDotFollowsTheFormula() throws {
    let renderer = try sparkRenderer()
    // Its centre is (100 + 30.5, 100 - 20.5), the centre of pixel (130, 79), and its size 4 pixels.
    let dot = Spark(head: SIMD2(0.305, 0.205), tail: SIMD2(0.305, 0.205), size: 0.04, brightness: 0.5)
    let scene = sparkScene([dot])
    let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: 200, height: 200)
    #expect(uniforms.pixelsPerUnit == 100)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    let frame = try render(renderer, scene: scene, width: 200, height: 200)
    for (dx, dy) in [(0, 0), (2, 0), (4, 0), (0, 8), (3, 4)] {
        let d = Double(dx * dx + dy * dy).squareRoot()
        let measured = frame.glowLevel(x: 130 + dx, y: 79 + dy, of: scene.glowColour)
        let expected = sparkLevel(d, brightness: 0.5, sigma: 4)
        #expect(abs(measured - expected) <= 0.01, "offset (\(dx), \(dy)): \(measured) against \(expected)")
    }
    let beyond = notBlackBeyond(12.5, of: SIMD2(130.5, 79.5), in: frame)
    #expect(beyond.checked > 0)
    #expect(beyond.notBlack == 0, "\(beyond.notBlack) of \(beyond.checked) pixels beyond 12.5 px are not black")
}

@MainActor
@Test func aStreakFollowsTheFormula() throws {
    let renderer = try sparkRenderer()
    // From the centre of pixel (120, 89) to that of pixel (140, 89), 3 pixels in size.
    let level = { (frame: Frame, x: Int, y: Int) in frame.glowLevel(x: x, y: y, of: SceneState.restGlowColour) }
    let streak = Spark(head: SIMD2(0.405, 0.105), tail: SIMD2(0.205, 0.105), size: 0.03, brightness: 0.5)
    let frame = try render(renderer, scene: sparkScene([streak]), width: 200, height: 200)
    let atOneSigma = sparkLevel(3, brightness: 0.5, sigma: 3)
    #expect(abs(atOneSigma - 0.5 * (exp(-1) - exp(-9)) / (1 - exp(-9))) <= 1e-12)
    let checks: [(x: Int, y: Int, expected: Double)] = [
        (130, 89, 0.5), (130, 86, atOneSigma), (143, 89, atOneSigma), (143, 93, sparkLevel(5, brightness: 0.5, sigma: 3)),
    ]
    for (x, y, expected) in checks {
        let measured = level(frame, x, y)
        #expect(abs(measured - expected) <= 0.01, "(\(x), \(y)): \(measured) against \(expected)")
    }

    // On a slant, from the centre of pixel (110, 89) to that of pixel (120, 79).
    let slant = Spark(head: SIMD2(0.205, 0.205), tail: SIMD2(0.105, 0.105), size: 0.03, brightness: 0.5)
    let slanted = try render(renderer, scene: sparkScene([slant]), width: 200, height: 200)
    let slantChecks: [(x: Int, y: Int, expected: Double)] = [
        (115, 84, 0.5), (118, 87, sparkLevel(3 * 2.squareRoot(), brightness: 0.5, sigma: 3)),
    ]
    for (x, y, expected) in slantChecks {
        let measured = level(slanted, x, y)
        #expect(abs(measured - expected) <= 0.01, "slanted, (\(x), \(y)): \(measured) against \(expected)")
    }
}

@MainActor
@Test func sparksAdd() throws {
    let renderer = try sparkRenderer()
    let dot = Spark(head: SIMD2(0.305, 0.205), tail: SIMD2(0.305, 0.205), size: 0.04, brightness: 0.2)
    let scene = sparkScene([dot, dot])
    let frame = try render(renderer, scene: scene, width: 200, height: 200)
    let measured = frame.glowLevel(x: 130, y: 79, of: scene.glowColour)
    #expect(abs(measured - 0.4) <= 0.01, "\(measured) against 0.4")
}

@MainActor
@Test func theSmallestSparkIsWidenedAndDimmed() throws {
    let renderer = try sparkRenderer()
    // 0.2 pixels in size, drawn 0.8 pixels wide at a quarter of its brightness.
    let dot = Spark(head: SIMD2(0.305, 0.205), tail: SIMD2(0.305, 0.205), size: 0.002, brightness: 0.8)
    let scene = sparkScene([dot])
    let frame = try render(renderer, scene: scene, width: 200, height: 200)
    let centre = frame.glowLevel(x: 130, y: 79, of: scene.glowColour)
    #expect(abs(centre - 0.2) <= 0.01, "\(centre) against 0.2")
    let expected = sparkLevel(1, brightness: 0.2, sigma: 0.8)
    let beside = frame.glowLevel(x: 131, y: 79, of: scene.glowColour)
    #expect(abs(beside - expected) <= 0.01, "\(beside) against \(expected)")
    let beyond = notBlackBeyond(3, of: SIMD2(130.5, 79.5), in: frame)
    #expect(beyond.checked > 0)
    #expect(beyond.notBlack == 0, "\(beyond.notBlack) of \(beyond.checked) pixels beyond 3 px are not black")
}

/// The warped scene of raysMatchTheReferenceOnThinShapes at `eyeScale`, with the sparks of
/// `ParticleSystem(seed: 7)` after a burst of 300 and 40 steps at a flow speed of 0.6 and an emission
/// rate of 300, at a strength of 1.5.
private func sparkReferenceScene(eyeScale: Float) -> SceneState {
    var scene = spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
    scene.bulge = 0.2
    scene.bulgeRadius = 0.3
    scene.ringRadii = SIMD4(0.15, 0.35, 0.6, 0.85)
    scene.ringStrengths = SIMD4(0.03, 0.025, 0.02, 0.015)
    scene.ringWidth = 0.07
    scene.wobbleStrength = 0.02
    scene.wobblePhases = SIMD3(0.4, 2.1, 4.0)
    scene.sparks = simulatedSparks(seed: 7, burst: 300, steps: 40, flowSpeed: 0.6, emissionRate: 300)
    scene.sparkStrength = 1.5
    return scene
}

@MainActor
@Test func sparksMatchTheReferenceOnThinShapes() throws {
    let mask = spokedMask()
    let renderer = try makeRenderer(mask: mask, geometry: spokedGlowGeometry)
    let field = try storedField(of: mask, device: renderer.device)
    // s = 0.6, 1.13 and 2.7, as in glowMatchesTheReferenceOnThinShapes.
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        let scene = sparkReferenceScene(eyeScale: eyeScale)
        let (_, reference) = try expectRayBounds(renderer, field: field, scene: scene, width: width, height: height)
        // The sparks show: some pixel is lit by them well beyond the reference's tolerance.
        let lit = (0 ..< height).contains { y in (0 ..< width).contains { reference.sparks(x: $0, y: y) > 0.1 } }
        #expect(lit, "eye scale \(eyeScale): no pixel is lit by the sparks")
    }
}

/// The ring with a hole of theHoleStaysBlackUnderTheRays, between 20 and 45 source pixels of the
/// centre of a 128 x 128 field with a gap to the right, and its geometry.
private func ringWithAHole() -> (mask: AlphaMask, geometry: ArtGeometry) {
    let mask = hardMask(width: 128, height: 128) { x, y in
        let dx = Double(x) + 0.5 - 64
        let dy = Double(y) + 0.5 - 64
        let distance = (dx * dx + dy * dy).squareRoot()
        let inGap = dx > 0 && abs(dy) < 3
        return distance > 20 && distance < 45 && !inGap
    }
    let geometry = ArtGeometry(
        width: 128, height: 128, centre: SIMD2(64, 64), radius: 64, holeRadius: 20, rimRadius: 40
    )
    return (mask, geometry)
}

@MainActor
@Test func sparksAreDrawnUnderTheEyeAndOutOfTheHole() throws {
    let (mask, geometry) = ringWithAHole()
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    let field = try storedField(of: mask, device: renderer.device)
    // The scene of theHoleStaysBlackUnderTheRays at s = 1, a scene unit 64 pixels, with one spark at
    // the centre 30 pixels in size.
    let plain = SceneState(
        eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9),
        haloStrength: 0.3, haloRadius: 4.0 / 64, hazeStrength: 0.4, hazeRadius: 30.0 / 64,
        rayStrength: 0.5, rayLength: 0.5
    )
    var scene = plain
    scene.sparks = [Spark(head: .zero, tail: .zero, size: 30.0 / 64, brightness: 1)]
    scene.sparkStrength = 2
    let size = 128
    let uniforms = SceneUniforms(scene: scene, geometry: geometry, width: size, height: size)
    #expect(uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel == 1)
    let (frame, reference) = try expectRayBounds(renderer, field: field, scene: scene, width: size, height: size)
    let without = try render(renderer, scene: plain, width: size, height: size)

    let centre = Double(size) / 2
    var inHole = 0
    var notBlack = 0
    var covered = 0
    var coveredChanged = 0
    var brighter = 0
    for y in 0 ..< size {
        for x in 0 ..< size {
            let dx = Double(x) + 0.5 - centre
            let dy = Double(y) + 0.5 - centre
            let distance = (dx * dx + dy * dy).squareRoot()
            if distance <= 18 {
                inHole += 1
                if !frame[x, y].isBlack { notBlack += 1 }
            }
            if reference[x, y] == 1 {
                covered += 1
                if frame.pixels[y * size + x] != without.pixels[y * size + x] { coveredChanged += 1 }
            }
            if reference[x, y] == 0 && distance > 45 && frame[x, y].blue > without[x, y].blue {
                brighter += 1
            }
        }
    }
    #expect(inHole > 0)
    #expect(notBlack == 0, "\(notBlack) of \(inHole) pixels within 18 pixels are not black")
    #expect(covered > 0)
    #expect(coveredChanged == 0, "\(coveredChanged) of \(covered) fully covered pixels changed")
    #expect(brighter >= 1, "no uncovered pixel outside the ring is brighter with the spark")
}

@MainActor
@Test func sparksBeyondTheCapAreIgnored() throws {
    let renderer = try sparkRenderer()
    var generator = SeededGenerator(seed: 99)
    let sparks = (0 ..< 5000).map { _ in
        let head = SIMD2(generator.nextUnit() * 1.8 - 0.9, generator.nextUnit() * 1.8 - 0.9)
        return Spark(head: head, tail: head - SIMD2(0.01, 0.005), size: 0.003, brightness: 0.3)
    }
    let all = try render(renderer, scene: sparkScene(sparks), width: 200, height: 200)
    let capped = try render(renderer, scene: sparkScene(Array(sparks.prefix(4096))), width: 200, height: 200)
    #expect(all == capped)
    // The cap's last sparks are drawn: fewer than the cap is another frame.
    let fewer = try render(renderer, scene: sparkScene(Array(sparks.prefix(4000))), width: 200, height: 200)
    #expect(fewer != capped)
}

@MainActor
@Test func sparksAreStillAndRepeatable() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    // s = 1.13.
    let scene = sparkReferenceScene(eyeScale: 1.017)
    let first = try render(renderer, scene: scene, width: 240, height: 200)
    let second = try render(renderer, scene: scene, width: 240, height: 200)
    #expect(first == second)

    // Other scenes, with more sparks, with fewer and with none, at other sizes, then the scene again:
    // what a fresh renderer draws.
    var more = scene
    more.sparks = simulatedSparks(seed: 8, burst: 2000, steps: 60, flowSpeed: 0.6, emissionRate: 1000)
    var fewer = scene
    fewer.sparks = Array(scene.sparks.prefix(20))
    var none = scene
    none.sparks = []
    for (other, width, height) in [(more, 300, 256), (fewer, 161, 121), (none, 240, 200), (more, 240, 200)] {
        _ = try render(renderer, scene: other, width: width, height: height)
    }
    let again = try render(renderer, scene: scene, width: 240, height: 200)
    let fresh = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    #expect(again == first)
    #expect(try render(fresh, scene: scene, width: 240, height: 200) == first)

    // Frames one after another, each waited for, reuse the buffers they have given back.
    let reuse = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    for _ in 0 ..< 20 {
        _ = try render(reuse, scene: scene, width: 240, height: 200)
    }
    #expect(reuse.sparkBufferCount <= 4, "\(reuse.sparkBufferCount) buffers")

    // Six sizes: the first two are dropped as the last two arrive.
    let sizes = [(240, 200), (161, 121), (300, 256), (200, 240), (99, 77), (128, 96)]
    let sized = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    for (width, height) in sizes {
        _ = try render(sized, scene: scene, width: width, height: height)
    }
    #expect(sized.sparkTargetSizeCount == 4)
    #expect(sized.rayTargetSizeCount == 4)
}

// MARK: - Embers

@Test func uniformsCarryTheEmbers() {
    let ember = Spark(head: SIMD2(0.3, 0.2), tail: SIMD2(0.3, 0.2), size: 0.01, brightness: 1)
    var scene = SceneState(
        eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9), embers: [ember], emberStrength: 2, emberColour: SIMD3(0.9, 0.2, 0.6)
    )
    func uniforms() -> SceneUniforms { SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96) }
    #expect(uniforms().emberStrength == 2)
    #expect(uniforms().emberColour == SIMD4(
        SceneUniforms.decode(0.9), SceneUniforms.decode(0.2), SceneUniforms.decode(0.6), 1
    ))
    // Without embers the strength is carried as none.
    scene.embers = []
    #expect(uniforms().emberStrength == 0)
    // A negative strength is none.
    scene.embers = [ember]
    scene.emberStrength = -1
    #expect(uniforms().emberStrength == 0)
    // The sparks' strength does not depend on the embers, nor the embers' on the sparks.
    scene.emberStrength = 2
    scene.sparkStrength = 1.5
    #expect(uniforms().sparkStrength == 0)
    #expect(uniforms().emberStrength == 2)
}

/// The embers of `EmberSystem(seed:)` after `steps` steps of 1/60 s, born on a ring of 24 points at
/// 0.6 eye units at an eye scale of `eyeScale` and `emissionRate` a second.
private func simulatedEmbers(seed: UInt64, steps: Int, eyeScale: Float, emissionRate: Float) -> [Spark] {
    let ring = (0 ..< 24).map { index in
        let angle = Float(index) * Float.pi / 12
        return SIMD2<Float>(0.6 * cos(angle), 0.6 * sin(angle))
    }
    var system = EmberSystem(seed: seed)
    for _ in 0 ..< steps {
        system.advance(by: 1.0 / 60, eyeScale: eyeScale, emissionRate: emissionRate, sources: ring)
    }
    return system.sparks()
}

@MainActor
@Test func withoutEmbersOrAnEmberStrengthThereAreNoEmbers() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    let embers = simulatedEmbers(seed: 3, steps: 120, eyeScale: 1, emissionRate: 300)
    #expect(!embers.isEmpty)
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        // With the sparks and without.
        let withoutSparks = spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
        for plain in [sparkReferenceScene(eyeScale: eyeScale), withoutSparks] {
            #expect(plain.embers.isEmpty && plain.emberStrength == 0)
            let plainFrame = try render(renderer, scene: plain, width: width, height: height)
            var noEmbers = plain
            noEmbers.emberStrength = 1.5
            noEmbers.emberColour = SIMD3(0.9, 0.2, 0.6)
            let noEmbersFrame = try render(renderer, scene: noEmbers, width: width, height: height)
            #expect(noEmbersFrame == plainFrame, "eye scale \(eyeScale)")
            var noStrength = plain
            noStrength.embers = embers
            noStrength.emberColour = SIMD3(0.9, 0.2, 0.6)
            noStrength.emberStrength = 0
            let noStrengthFrame = try render(renderer, scene: noStrength, width: width, height: height)
            #expect(noStrengthFrame == plainFrame, "eye scale \(eyeScale)")
        }
    }

    // Without sparks the pass was never drawn, so nothing was made for it.
    let bare = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    var scene = spokedRayScene(eyeScale: 0.9, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
    scene.emberStrength = 1.5
    _ = try render(bare, scene: scene, width: 160, height: 120)
    scene.embers = embers
    scene.emberStrength = 0
    _ = try render(bare, scene: scene, width: 160, height: 120)
    #expect(bare.sparkTargetSizeCount == 0)
    #expect(bare.sparkBufferCount == 0)
}

/// The scene of `sparkRenderer` with a glow colour of its own and no glow: only `sparks`, at a
/// strength of 1, and `embers`, at a strength of `emberStrength` in `emberColour`.
private func emberScene(
    sparks: [Spark] = [],
    embers: [Spark],
    emberStrength: Float = 0.6,
    emberColour: SIMD3<Float> = SIMD3(0.9, 0.2, 0.6)
) -> SceneState {
    SceneState(
        eyeScale: 1, colour: SIMD3(0.2, 0.5, 0.9), glowColour: SIMD3(0.4, 0.8, 0.5),
        sparks: sparks, sparkStrength: 1, embers: embers, emberStrength: emberStrength, emberColour: emberColour
    )
}

@MainActor
@Test func anEmberLightsItsPixelsInItsOwnColour() throws {
    let renderer = try sparkRenderer()
    // An ember at the centre of pixel (130, 79), 4 pixels in size, and a spark at that of pixel
    // (60, 129), far apart.
    let ember = Spark(head: SIMD2(0.305, 0.205), tail: SIMD2(0.305, 0.205), size: 0.04, brightness: 0.5)
    let spark = Spark(head: SIMD2(-0.395, -0.295), tail: SIMD2(-0.395, -0.295), size: 0.04, brightness: 0.5)
    let scene = emberScene(sparks: [spark], embers: [ember])
    let frame = try render(renderer, scene: scene, width: 200, height: 200)

    // The ember's light is its colour in linear light times its strength and its level, channel by
    // channel, as a spark's level is.
    let linearEmber = SIMD3(
        Double(SceneUniforms.decode(0.9)), Double(SceneUniforms.decode(0.2)), Double(SceneUniforms.decode(0.6))
    )
    for (dx, dy) in [(0, 0), (2, 0), (0, 3), (3, 3)] {
        let d = Double(dx * dx + dy * dy).squareRoot()
        let level = 0.6 * sparkLevel(d, brightness: 0.5, sigma: 4)
        let pixel = frame[130 + dx, 79 + dy]
        let measured = SIMD3(
            Double(SceneUniforms.decode(Float(pixel.red) / 1023)),
            Double(SceneUniforms.decode(Float(pixel.green) / 1023)),
            Double(SceneUniforms.decode(Float(pixel.blue) / 1023))
        )
        let expected = linearEmber * level
        for channel in 0 ..< 3 {
            #expect(
                abs(measured[channel] - expected[channel]) <= 0.003,
                "offset (\(dx), \(dy)), channel \(channel): \(measured[channel]) against \(expected[channel])"
            )
        }
    }

    // In the ember's colour, not the glow's; and the spark in the glow's: each pixel's red and green
    // over its blue, in linear light, within 3% of its colour's.
    func near(_ measured: Double, _ expected: Double) -> Bool { abs(measured / expected - 1) <= 0.03 }
    let emberRatios = frame.linearRatios(x: 130, y: 79)
    #expect(near(emberRatios.red, linearEmber.x / linearEmber.z), "\(emberRatios)")
    #expect(near(emberRatios.green, linearEmber.y / linearEmber.z), "\(emberRatios)")
    let glow = scene.glowColour
    let glowBlue = Double(SceneUniforms.decode(glow.z))
    let sparkRatios = frame.linearRatios(x: 60, y: 129)
    #expect(near(sparkRatios.red, Double(SceneUniforms.decode(glow.x)) / glowBlue), "\(sparkRatios)")
    #expect(near(sparkRatios.green, Double(SceneUniforms.decode(glow.y)) / glowBlue), "\(sparkRatios)")

    // The spark is drawn as it is without the ember, and nothing else is lit.
    let sparkOnly = try render(renderer, scene: emberScene(sparks: [spark], embers: []), width: 200, height: 200)
    for y in 0 ..< 200 {
        for x in 0 ..< 200 {
            let fromEmber = SIMD2(Double(x) + 0.5 - 130.5, Double(y) + 0.5 - 79.5)
            if (fromEmber * fromEmber).sum() > 13 * 13 {
                #expect(frame.pixels[y * 200 + x] == sparkOnly.pixels[y * 200 + x], "(\(x), \(y))")
            }
        }
    }
}

@MainActor
@Test func theHoleIsNotLitByTheEmbers() throws {
    // The field of `sparkRenderer` with the disc moved off the centre, and a hole of 20 source pixels
    // about the centre; s = 1.
    let mask = hardMask(width: 200, height: 200) { x, y in
        let dx = Double(x) + 0.5 - 30
        let dy = Double(y) + 0.5 - 30
        return dx * dx + dy * dy <= 9
    }
    let geometry = ArtGeometry(
        width: 200, height: 200, centre: SIMD2(100, 100), radius: 100, holeRadius: 20, rimRadius: 0
    )
    let renderer = try makeRenderer(mask: mask, geometry: geometry)
    // A bright ember at the centre, 8 pixels in size, and one 50 pixels to the right.
    let inHole = Spark(head: .zero, tail: .zero, size: 0.08, brightness: 1)
    let outside = Spark(head: SIMD2(0.505, 0.005), tail: SIMD2(0.505, 0.005), size: 0.04, brightness: 1)
    let scene = emberScene(embers: [inHole, outside], emberStrength: 3)
    let frame = try render(renderer, scene: scene, width: 200, height: 200)

    var checked = 0
    var notBlack = 0
    for y in 0 ..< 200 {
        for x in 0 ..< 200 {
            let dx = Double(x) + 0.5 - 100
            let dy = Double(y) + 0.5 - 100
            guard (dx * dx + dy * dy).squareRoot() <= 20 else { continue }
            checked += 1
            if !frame[x, y].isBlack { notBlack += 1 }
        }
    }
    #expect(checked > 0)
    #expect(notBlack == 0, "\(notBlack) of \(checked) pixels in the hole are not black")
    #expect(frame[150, 99].red > 100)
}

@MainActor
@Test func embersBeyondTheCapAreIgnored() throws {
    let renderer = try sparkRenderer()
    var generator = SeededGenerator(seed: 98)
    let embers = (0 ..< 1500).map { _ in
        let head = SIMD2(generator.nextUnit() * 1.8 - 0.9, generator.nextUnit() * 1.8 - 0.9)
        return Spark(head: head, tail: head, size: 0.004, brightness: 0.5)
    }
    #expect(EmberSystem.hardCap == 1024)
    let all = try render(renderer, scene: emberScene(embers: embers), width: 200, height: 200)
    let capped = try render(renderer, scene: emberScene(embers: Array(embers.prefix(1024))), width: 200, height: 200)
    #expect(all == capped)
    // The cap's last embers are drawn: fewer than the cap is another frame.
    let fewer = try render(renderer, scene: emberScene(embers: Array(embers.prefix(1000))), width: 200, height: 200)
    #expect(fewer != capped)
}

// MARK: - Colour bands

@Test func uniformsCarryTheColourBands() {
    // Radii and the width in eye radii, carried in source pixels of an eye 40 of them in radius.
    let colours: [SIMD3<Float>] = [
        SIMD3(0.9, 0.3, 0.1), SIMD3(0.2, 0.8, 0.4), SIMD3(0.5, 0.5, 0.5), SIMD3(0.1, 0.2, 0.9), SIMD3(1, 1, 0),
    ]
    let bands = [
        ColourBand(radius: 0.25, strength: 1, colour: colours[0]),
        ColourBand(radius: 0.5, strength: 0.4, colour: colours[1]),
        ColourBand(radius: 1.1, strength: 1.5, colour: colours[2]),
        ColourBand(radius: 0, strength: -0.2, colour: colours[3]),
        ColourBand(radius: 0.75, strength: 1, colour: colours[4]),
    ]
    var scene = SceneState(eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9), colourBands: bands, colourBandWidth: 0.1)
    func uniforms() -> SceneUniforms { SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96) }
    func linear(_ colour: SIMD3<Float>, _ strength: Float) -> SIMD4<Float> {
        SIMD4(SceneUniforms.decode(colour.x), SceneUniforms.decode(colour.y), SceneUniforms.decode(colour.z), strength)
    }
    // The first four, each colour in linear light with its strength held between 0 and 1; the fifth
    // is ignored.
    #expect(uniforms().colourBand0 == linear(colours[0], 1))
    #expect(uniforms().colourBand1 == linear(colours[1], 0.4))
    #expect(uniforms().colourBand2 == linear(colours[2], 1))
    #expect(uniforms().colourBand3 == linear(colours[3], 0))
    #expect(uniforms().colourBandRadii == SIMD4(0.25 * 40, 0.5 * 40, 1.1 * 40, 0))
    #expect(uniforms().colourBandWidth == 0.1 * 40)
    // Neither the eye's size nor the target's changes them: they are in the field's own pixels.
    let carried = uniforms()
    scene.eyeScale = 0.9
    let resized = SceneUniforms(scene: scene, geometry: geometry, width: 256, height: 300)
    #expect(resized.colourBandRadii == carried.colourBandRadii)
    #expect(resized.colourBandWidth == carried.colourBandWidth)

    // Fewer bands leave the other slots without one.
    scene.colourBands = [bands[1]]
    #expect(uniforms().colourBand0 == linear(colours[1], 0.4))
    #expect(uniforms().colourBand1 == .zero)
    #expect(uniforms().colourBand2 == .zero)
    #expect(uniforms().colourBand3 == .zero)
    #expect(uniforms().colourBandRadii == SIMD4(0.5 * 40, 0, 0, 0))

    // None at all, and a width of 0 or less is taken as a tiny one.
    scene.colourBands = []
    scene.colourBandWidth = 0
    #expect(uniforms().colourBand0 == .zero && uniforms().colourBand3 == .zero)
    #expect(uniforms().colourBandRadii == .zero)
    #expect(uniforms().colourBandWidth == 1e-6 * 40)
    scene.colourBandWidth = -1
    #expect(uniforms().colourBandWidth == 1e-6 * 40)
}

/// The eye's colour and a band's, both under the shoulder's knee in linear light.
private let bandEyeColour = SIMD3<Float>(0.2, 0.5, 0.9)
private let bandColour = SIMD3<Float>(0.9, 0.3, 0.1)

/// The synthetic disc at an eye scale of 0.5, drawn 256 x 192: a radius of 48 drawable pixels about
/// (128, 96), 1.2 drawable pixels to a source pixel, with `bands` one drawable pixel, 1/48 eye radii,
/// wide, and a glow of `haloStrength` and `hazeStrength`.
private func bandScene(_ bands: [ColourBand], haloStrength: Float = 0, hazeStrength: Float = 0) -> SceneState {
    SceneState(
        eyeScale: 0.5, colour: bandEyeColour, haloStrength: haloStrength, hazeStrength: hazeStrength,
        colourBands: bands, colourBandWidth: 1.0 / 48
    )
}

/// The distance, in drawable pixels, of the centre of pixel (x, y) of a 256 x 192 frame from its centre.
private func distanceFromBandCentre(_ x: Int, _ y: Int) -> Double {
    let dx = Double(x) + 0.5 - 128
    let dy = Double(y) + 0.5 - 96
    return (dx * dx + dy * dy).squareRoot()
}

@MainActor
@Test func aColourBandColoursTheEyeAtItsRadius() throws {
    let renderer = try makeRenderer(square: false)
    // The band at the distance of pixel (152, 96)'s centre, 24.5 pixels across and half a pixel down.
    let crest = distanceFromBandCentre(152, 96)
    let band = ColourBand(radius: Float(crest / 48), strength: 1, colour: bandColour)
    let frame = try render(renderer, scene: bandScene([band]), width: 256, height: 192)

    // At its radius, on every side, the eye is in the band's colour.
    for (x, y) in [(152, 96), (103, 96), (128, 71), (128, 120)] {
        #expect(frame[x, y].has(bandColour), "(\(x), \(y)): \(frame[x, y])")
    }
    // Far from it, inward and outward, the eye is in its own colour.
    for (x, y) in [(128, 96), (129, 96), (127, 95), (140, 96), (168, 96), (128, 136)] {
        #expect(frame[x, y].has(bandEyeColour), "(\(x), \(y)): \(frame[x, y])")
    }
    // Beyond the eye there is nothing.
    #expect(frame[2, 2].isBlack)
    #expect(frame[180, 96].isBlack)

    // A pixel off the crest takes the band's colour by exp(-x * x), x its distance from the crest over
    // the width, mixed with the eye's in linear light.
    for (x, y) in [(153, 96), (151, 96), (154, 96), (128, 69)] {
        let off = distanceFromBandCentre(x, y) - crest
        let share = exp(-off * off)
        let pixel = frame[x, y]
        let measured = [pixel.red, pixel.green, pixel.blue].map { Double(SceneUniforms.decode(Float($0) / 1023)) }
        for channel in 0 ..< 3 {
            let eye = Double(SceneUniforms.decode(bandEyeColour[channel]))
            let band = Double(SceneUniforms.decode(bandColour[channel]))
            let expected = eye + (band - eye) * share
            #expect(
                abs(measured[channel] - expected) <= 0.003,
                "(\(x), \(y)), channel \(channel): \(measured[channel]) against \(expected)"
            )
        }
    }
}

@MainActor
@Test func withoutABandWithAStrengthTheFrameIsUnchanged() throws {
    let renderer = try makeRenderer(square: false)
    let plain = try render(renderer, scene: bandScene([], haloStrength: 0.05, hazeStrength: 0.2), width: 256, height: 192)
    // A band of strength 0, anywhere, changes nothing.
    for radius in [Float(0), 0.3, 0.5, 1] {
        let weak = ColourBand(radius: radius, strength: 0, colour: bandColour)
        let frame = try render(
            renderer, scene: bandScene([weak, weak], haloStrength: 0.05, hazeStrength: 0.2), width: 256, height: 192
        )
        #expect(frame == plain, "radius \(radius)")
    }
}

@MainActor
@Test func aColourBandChangesTheEyeAloneAndBeyondFourAreIgnored() throws {
    let renderer = try makeRenderer(square: false)
    let plain = try render(renderer, scene: bandScene([], haloStrength: 0.05, hazeStrength: 0.2), width: 256, height: 192)
    let bands = [Float(0.2), 0.4, 0.6, 0.8].map { ColourBand(radius: $0, strength: 1, colour: bandColour) }
    let banded = try render(
        renderer, scene: bandScene(bands, haloStrength: 0.05, hazeStrength: 0.2), width: 256, height: 192
    )

    // The glow is untouched: wherever the eye does not reach the pixel, the frame is the plain one.
    var outside = 0
    var changedInside = 0
    for y in 0 ..< 192 {
        for x in 0 ..< 256 {
            let distance = distanceFromBandCentre(x, y)
            if distance > 49.5 {
                outside += 1
                #expect(banded.pixels[y * 256 + x] == plain.pixels[y * 256 + x], "(\(x), \(y))")
            } else if banded.pixels[y * 256 + x] != plain.pixels[y * 256 + x] {
                changedInside += 1
            }
        }
    }
    #expect(outside > 0)
    #expect(changedInside > 0)

    // A fifth band is not drawn.
    let fifth = ColourBand(radius: 0.1, strength: 1, colour: SIMD3(1, 1, 0))
    let five = try render(
        renderer, scene: bandScene(bands + [fifth], haloStrength: 0.05, hazeStrength: 0.2), width: 256, height: 192
    )
    #expect(five == banded)
}

// MARK: - Beams

@Test func uniformsCarryTheBeams() {
    let segment = Spark(head: SIMD2(0.3, 0.2), tail: SIMD2(0.2, 0.1), size: 0.01, brightness: 1)
    var scene = SceneState(
        eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9), beams: [segment], beamStrength: 2, beamColour: SIMD3(0.9, 0.2, 0.6)
    )
    func uniforms() -> SceneUniforms { SceneUniforms(scene: scene, geometry: geometry, width: 128, height: 96) }
    #expect(uniforms().beamStrength == 2)
    #expect(uniforms().beamColour == SIMD4(
        SceneUniforms.decode(0.9), SceneUniforms.decode(0.2), SceneUniforms.decode(0.6), 1
    ))
    // Without segments the strength is carried as none.
    scene.beams = []
    #expect(uniforms().beamStrength == 0)
    // A negative strength is none.
    scene.beams = [segment]
    scene.beamStrength = -1
    #expect(uniforms().beamStrength == 0)
    // The beams' strength does not depend on the embers', nor the embers' on the beams'.
    scene.beamStrength = 2
    scene.emberStrength = 1.5
    #expect(uniforms().emberStrength == 0)
    #expect(uniforms().beamStrength == 2)
    #expect(Renderer.beamSegmentLimit == 3072)
}

/// A renderer for the beams on their own, as `sparkRenderer` is for the sparks: a 200 x 200 field
/// holding only a disc of radius 3 source pixels about (30, 30), out of the beams' way, with its centre
/// at (100, 100), a radius of 100 source pixels, and a hole of `holeRadius`. On a 200 x 200 target at an eye scale of 1, s = 1 and
/// drawable positions are source positions; the beam texture is 100 x 100, a texel to every two
/// source pixels.
@MainActor
private func beamRenderer(holeRadius: Float = 0) throws -> Renderer {
    let mask = hardMask(width: 200, height: 200) { x, y in
        let dx = Double(x) + 0.5 - 30
        let dy = Double(y) + 0.5 - 30
        return dx * dx + dy * dy <= 9
    }
    let geometry = ArtGeometry(
        width: 200, height: 200, centre: SIMD2(100, 100), radius: 100, holeRadius: holeRadius, rimRadius: 0
    )
    return try makeRenderer(mask: mask, geometry: geometry)
}

/// The beams' colour of the beam tests, under the shoulder's knee in linear light.
private let beamColour = SIMD3<Float>(0.9, 0.5, 0.7)

/// The scene of `beamRenderer`: no glow and no rays, only `beams`, at `strength` in `beamColour`.
private func beamScene(_ beams: [Spark], strength: Float = 0.6, eyeScale: Float = 1) -> SceneState {
    SceneState(
        eyeScale: eyeScale, colour: SIMD3(0.2, 0.5, 0.9), beams: beams, beamStrength: strength, beamColour: beamColour
    )
}

/// The beam texture's light at source position (x, y) for `segments` in eye units, drawn over a field
/// laid out as `geometry`, as the formulas say: each segment's ends at the centre plus its position,
/// y flipped, times the radius, then in texels of a texture of half the field's size, rounded up, its
/// sigma its size in texels but no less than 0.8, its brightness dimmed by the same factor, its level at
/// each texel centre the sparks' Gaussian of the distance to it, and the greatest of the levels kept.
/// Read bilinearly between texel centres, clamped to the edge, and 0 outside the field's rectangle.
private func referenceBeamLight(_ segments: [Spark], geometry: ArtGeometry, x: Double, y: Double) -> Double {
    let artWidth = Double(geometry.width)
    let artHeight = Double(geometry.height)
    guard x >= 0, y >= 0, x <= artWidth, y <= artHeight else { return 0 }
    let width = (geometry.width + 1) / 2
    let height = (geometry.height + 1) / 2
    let scaleX = Double(width) / artWidth
    let scaleY = Double(height) / artHeight
    let centre = SIMD2(Double(geometry.centre.x), Double(geometry.centre.y))
    let radius = Double(geometry.radius)
    func texel(_ i: Int, _ j: Int) -> Double {
        let p = SIMD2(Double(i) + 0.5, Double(j) + 0.5)
        var best = 0.0
        for segment in segments {
            func toTexels(_ point: SIMD2<Float>) -> SIMD2<Double> {
                let source = centre + SIMD2(Double(point.x), -Double(point.y)) * radius
                return SIMD2(source.x * scaleX, source.y * scaleY)
            }
            let head = toTexels(segment.head)
            let tail = toTexels(segment.tail)
            let size = Double(segment.size) * radius * 0.5 * (scaleX + scaleY)
            let sigma = max(size, 0.8)
            let brightness = segment.size > 0 ? Double(segment.brightness) * min(size / sigma, 1) : 0
            let along = head - tail
            let lengthSquared = (along * along).sum()
            let t = lengthSquared > 0 ? min(max(((p - tail) * along).sum() / lengthSquared, 0), 1) : 0
            let offset = p - (tail + t * along)
            let d = (offset * offset).sum().squareRoot()
            best = max(best, sparkLevel(d, brightness: brightness, sigma: sigma))
        }
        return best
    }
    let u = x * scaleX - 0.5
    let v = y * scaleY - 0.5
    let x0 = u.rounded(.down)
    let y0 = v.rounded(.down)
    let fx = u - x0
    let fy = v - y0
    let left = min(max(Int(x0), 0), width - 1)
    let right = min(max(Int(x0) + 1, 0), width - 1)
    let top = min(max(Int(y0), 0), height - 1)
    let bottom = min(max(Int(y0) + 1, 0), height - 1)
    let upper = texel(left, top) * (1 - fx) + texel(right, top) * fx
    let lower = texel(left, bottom) * (1 - fx) + texel(right, bottom) * fx
    return upper * (1 - fy) + lower * fy
}

/// The distance, in eye units, from `point` to the segment from `segment`'s tail to its head.
private func distance(from point: SIMD2<Double>, to segment: Spark) -> Double {
    let head = SIMD2(Double(segment.head.x), Double(segment.head.y))
    let tail = SIMD2(Double(segment.tail.x), Double(segment.tail.y))
    let along = head - tail
    let lengthSquared = (along * along).sum()
    let t = lengthSquared > 0 ? min(max(((point - tail) * along).sum() / lengthSquared, 0), 1) : 0
    let offset = point - (tail + t * along)
    return (offset * offset).sum().squareRoot()
}

/// The channels of pixel (x, y) of `frame`, decoded to linear light.
private func linearChannels(_ frame: Frame, _ x: Int, _ y: Int) -> SIMD3<Double> {
    let pixel = frame[x, y]
    return SIMD3(
        Double(SceneUniforms.decode(Float(pixel.red) / 1023)),
        Double(SceneUniforms.decode(Float(pixel.green) / 1023)),
        Double(SceneUniforms.decode(Float(pixel.blue) / 1023))
    )
}

@MainActor
@Test func withoutBeamsOrABeamStrengthThereAreNoBeams() throws {
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    let segment = Spark(head: SIMD2(0.5, 0.3), tail: SIMD2(0.2, 0.1), size: 0.02, brightness: 1)
    let cases: [(eyeScale: Float, width: Int, height: Int)] = [
        (0.66, 80, 60), (0.9, 160, 120), (1.017, 240, 200), (1.8984, 300, 256),
    ]
    for (eyeScale, width, height) in cases {
        // With the sparks, the warp and the rays, and with the rays alone.
        let withoutSparks = spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
        for plain in [sparkReferenceScene(eyeScale: eyeScale), withoutSparks] {
            #expect(plain.beams.isEmpty && plain.beamStrength == 0)
            let plainFrame = try render(renderer, scene: plain, width: width, height: height)
            var noBeams = plain
            noBeams.beamStrength = 2.5
            noBeams.beamColour = beamColour
            #expect(try render(renderer, scene: noBeams, width: width, height: height) == plainFrame, "eye scale \(eyeScale)")
            var noStrength = plain
            noStrength.beams = [segment, segment]
            noStrength.beamColour = beamColour
            noStrength.beamStrength = 0
            #expect(try render(renderer, scene: noStrength, width: width, height: height) == plainFrame, "eye scale \(eyeScale)")
        }
    }
    // The pass was never drawn, so nothing was made for it.
    #expect(!renderer.hasBeamTexture)
    #expect(renderer.beamBufferCount == 0)
}

@MainActor
@Test func aBeamLightsItsPixelsInItsOwnColourAsTheFormulaSays() throws {
    let renderer = try beamRenderer()
    // A slanted segment, 6 source pixels in size: a sigma of 3 texels.
    let segment = Spark(head: SIMD2(0.5, 0.25), tail: SIMD2(0.2, 0.1), size: 0.06, brightness: 0.8)
    let scene = beamScene([segment], strength: 0.7)
    let frame = try render(renderer, scene: scene, width: 200, height: 200)
    #expect(renderer.hasBeamTexture)
    #expect(renderer.beamBufferCount == 1)

    let linear = SIMD3(
        Double(SceneUniforms.decode(beamColour.x)), Double(SceneUniforms.decode(beamColour.y)),
        Double(SceneUniforms.decode(beamColour.z))
    )
    let geometry = renderer.geometry
    var checked = 0
    var lit = 0
    var notBlack = 0
    for y in 0 ..< 200 {
        for x in 0 ..< 200 {
            let px = Double(x) + 0.5
            let py = Double(y) + 0.5
            // The pixel's position in eye units, which here are source pixels over 100, y up; away
            // from the disc.
            let eye = SIMD2((px - 100) / 100, (100 - py) / 100)
            let fromDisc = ((px - 30) * (px - 30) + (py - 30) * (py - 30)).squareRoot()
            guard fromDisc > 10 else { continue }
            let fromBeam = distance(from: eye, to: segment) * 100
            if fromBeam <= 16 {
                // Within the beam: its light, channel by channel, as the formula says.
                let level = 0.7 * referenceBeamLight([segment], geometry: geometry, x: px, y: py)
                let measured = linearChannels(frame, x, y)
                for channel in 0 ..< 3 {
                    #expect(
                        abs(measured[channel] - linear[channel] * level) <= 0.003,
                        "(\(x), \(y)), channel \(channel): \(measured[channel]) against \(linear[channel] * level)"
                    )
                }
                checked += 1
                if level > 0.1 { lit += 1 }
            } else if fromBeam > 22, !frame[x, y].isBlack {
                // Beyond its reach of three sigmas and a texel's filtering, nothing.
                notBlack += 1
            }
        }
    }
    #expect(checked > 1000)
    #expect(lit > 100)
    #expect(notBlack == 0)

    // In the beam's colour: red and green over blue, in linear light, within 3% of the colour's.
    func near(_ measured: Double, _ expected: Double) -> Bool { abs(measured / expected - 1) <= 0.03 }
    let ratios = frame.linearRatios(x: 135, y: 82)
    #expect(near(ratios.red, linear.x / linear.z), "\(ratios)")
    #expect(near(ratios.green, linear.y / linear.z), "\(ratios)")
}

@MainActor
@Test func overlappingSegmentsTakeTheGreaterLightNotTheSum() throws {
    let renderer = try beamRenderer()
    let segment = Spark(head: SIMD2(0.5, 0.25), tail: SIMD2(0.2, 0.1), size: 0.06, brightness: 0.6)
    var dimmer = segment
    dimmer.brightness = 0.3
    var brighter = segment
    brighter.brightness = 1.2
    let single = try render(renderer, scene: beamScene([segment]), width: 200, height: 200)
    // The same segment twice, or with a dimmer one over it, is the segment once.
    #expect(try render(renderer, scene: beamScene([segment, segment]), width: 200, height: 200) == single)
    #expect(try render(renderer, scene: beamScene([dimmer, segment, dimmer]), width: 200, height: 200) == single)
    // A brighter one over it is the brighter one alone, and twice the light is another frame.
    let bright = try render(renderer, scene: beamScene([brighter]), width: 200, height: 200)
    #expect(try render(renderer, scene: beamScene([segment, brighter]), width: 200, height: 200) == bright)
    #expect(bright != single)

    // A segment cut in two at a point along it, the two joined end to end, is the whole segment:
    // the greater of the two lights is the light of the nearer, as the whole has it.
    let middle = segment.tail + (segment.head - segment.tail) * 0.4
    var first = segment
    first.head = middle
    var second = segment
    second.tail = middle
    let cut = try render(renderer, scene: beamScene([first, second]), width: 200, height: 200)
    var worst = 0
    for y in 0 ..< 200 {
        for x in 0 ..< 200 {
            let a = cut[x, y]
            let b = single[x, y]
            worst = max(worst, abs(a.red - b.red), abs(a.green - b.green), abs(a.blue - b.blue))
        }
    }
    #expect(worst <= 1)
}

@MainActor
@Test func theHoleIsNotLitByTheBeams() throws {
    // A hole of 20 source pixels about the centre.
    let renderer = try beamRenderer(holeRadius: 20)
    let across = Spark(head: SIMD2(0.6, 0), tail: SIMD2(-0.6, 0), size: 0.06, brightness: 1)
    let frame = try render(renderer, scene: beamScene([across], strength: 1), width: 200, height: 200)
    var checked = 0
    var notBlack = 0
    for y in 0 ..< 200 {
        for x in 0 ..< 200 {
            let dx = Double(x) + 0.5 - 100
            let dy = Double(y) + 0.5 - 100
            guard (dx * dx + dy * dy).squareRoot() <= 20 else { continue }
            checked += 1
            if !frame[x, y].isBlack { notBlack += 1 }
        }
    }
    #expect(checked > 0)
    #expect(notBlack == 0, "\(notBlack) of \(checked) pixels in the hole are not black")
    #expect(frame[150, 99].red > 100)
}

@MainActor
@Test func theEyeClipsTheBeams() throws {
    // The synthetic disc, 40 source pixels in radius about (80.5, 70.5), drawn at s = 1.2: a beam
    // across it lights the frame only beyond it, and the eye's own pixels are its colour alone.
    let renderer = try makeRenderer(square: false)
    let scene = SceneState(eyeScale: 0.5, colour: bandEyeColour)
    var lit = scene
    lit.beams = [Spark(head: SIMD2(1.6, 0.05), tail: SIMD2(-1.6, 0.05), size: 0.05, brightness: 1)]
    lit.beamStrength = 1
    lit.beamColour = beamColour
    let plain = try render(renderer, scene: scene, width: 256, height: 192)
    let frame = try render(renderer, scene: lit, width: 256, height: 192)
    var inside = 0
    var changedOutside = 0
    for y in 0 ..< 192 {
        for x in 0 ..< 256 {
            let distance = distanceFromBandCentre(x, y)
            if distance < 46 {
                inside += 1
                #expect(frame.pixels[y * 256 + x] == plain.pixels[y * 256 + x], "(\(x), \(y))")
            } else if frame.pixels[y * 256 + x] != plain.pixels[y * 256 + x] {
                changedOutside += 1
            }
        }
    }
    #expect(inside > 0)
    #expect(changedOutside > 100)
}

@MainActor
@Test func theBeamsCastNoRays() throws {
    // The spoked shapes with rays, and a bright beam over a corner of the field: away from the beam,
    // the frame is the one without it, rays and all.
    let renderer = try makeRenderer(mask: spokedMask(), geometry: spokedGlowGeometry)
    let segment = Spark(head: SIMD2(-0.9, -0.6), tail: SIMD2(-0.5, -0.9), size: 0.03, brightness: 1)
    for (eyeScale, width, height) in [(Float(0.9), 160, 120), (1.017, 240, 200)] {
        let plain = spokedRayScene(eyeScale: eyeScale, rayStrength: 0.5, rayLength: 0.4, rayOnset: 0.02)
        var lit = plain
        lit.beams = [segment]
        lit.beamStrength = 3
        lit.beamColour = beamColour
        var rayless = plain
        rayless.rayStrength = 0
        let plainFrame = try render(renderer, scene: plain, width: width, height: height)
        let litFrame = try render(renderer, scene: lit, width: width, height: height)
        let raylessFrame = try render(renderer, scene: rayless, width: width, height: height)
        let uniforms = SceneUniforms(scene: plain, geometry: spokedGlowGeometry, width: width, height: height)
        // Eye units to drawable pixels: the eye's radius in source pixels times s.
        let pixelsPerEyeUnit = Double(spokedGlowGeometry.radius * uniforms.pixelsPerUnit * uniforms.unitsPerSourcePixel)
        // The beam's reach in source pixels: three sigmas of 1.35 texels and a texel's filtering, at
        // two source pixels a texel, and a pixel more.
        let reach = (3 * 1.35 + 1) * 2 * pixelsPerEyeUnit / Double(spokedGlowGeometry.radius) + 1
        var away = 0
        var changedAway = 0
        var raysAway = 0
        var changedNear = 0
        for y in 0 ..< height {
            for x in 0 ..< width {
                let eye = SIMD2(
                    (Double(x) + 0.5 - 0.5 * Double(width)) / pixelsPerEyeUnit,
                    (0.5 * Double(height) - Double(y) - 0.5) / pixelsPerEyeUnit
                )
                let index = y * width + x
                if distance(from: eye, to: segment) * pixelsPerEyeUnit > reach {
                    away += 1
                    if litFrame.pixels[index] != plainFrame.pixels[index] { changedAway += 1 }
                    if plainFrame.pixels[index] != raylessFrame.pixels[index] { raysAway += 1 }
                } else if litFrame.pixels[index] != plainFrame.pixels[index] {
                    changedNear += 1
                }
            }
        }
        #expect(away > 0)
        #expect(changedAway == 0, "eye scale \(eyeScale): \(changedAway) pixels away from the beam changed")
        #expect(raysAway > 100, "eye scale \(eyeScale): the rays are not drawn away from the beam")
        #expect(changedNear > 10, "eye scale \(eyeScale): the beam is not drawn")
    }
}

@MainActor
@Test func theBeamsBendWithTheWarp() throws {
    let renderer = try beamRenderer()
    // A dot 0.3 eye units right of the centre, 2 source pixels in size: undistorted, at the centre of
    // pixel (130, 99).
    let dot = Spark(head: SIMD2(0.305, 0.005), tail: SIMD2(0.305, 0.005), size: 0.02, brightness: 1)
    var bulged = beamScene([dot], strength: 1)
    bulged.bulge = 0.5
    bulged.bulgeRadius = 0.5
    var ringed = beamScene([dot], strength: 1)
    ringed.ringRadii = SIMD4(0.36, 0, 0, 0)
    ringed.ringStrengths = SIMD4(0.07, 0, 0, 0)
    ringed.ringWidth = 0.14
    var wobbled = beamScene([dot], strength: 1)
    wobbled.wobbleStrength = 0.08
    wobbled.wobblePhases = SIMD3(0.4, 2.1, 4.0)

    let still = try render(renderer, scene: beamScene([dot], strength: 1), width: 200, height: 200)
    func brightest(_ frame: Frame) -> (x: Int, y: Int) {
        var best = (x: 0, y: 0)
        var level = -1
        for y in 0 ..< 200 {
            for x in 0 ..< 200 where frame[x, y].red > level {
                level = frame[x, y].red
                best = (x, y)
            }
        }
        return best
    }
    let unwarped = brightest(still)
    #expect(abs(unwarped.x - 130) <= 1 && abs(unwarped.y - 99) <= 1, "\(unwarped)")

    for (name, scene) in [("bulge", bulged), ("ring", ringed), ("wobble", wobbled)] {
        let frame = try render(renderer, scene: scene, width: 200, height: 200)
        let found = brightest(frame)
        // The warp maps the pixel where the light is found onto the dot.
        let uniforms = SceneUniforms(scene: scene, geometry: renderer.geometry, width: 200, height: 200)
        let warp = ReferenceWarp(uniforms: uniforms)
        let read = warp(x: (Double(found.x) + 0.5 - 100) / 100, y: (100 - Double(found.y) - 0.5) / 100)
        let dx = read.x - 0.305
        let dy = read.y - 0.005
        #expect((dx * dx + dy * dy).squareRoot() * 100 <= 1.5, "\(name): the light is at \(found), read at \(read)")
        // Not where the dot is drawn without the warp: the warp moves it there by some pixels.
        let moved = Double((found.x - unwarped.x) * (found.x - unwarped.x) + (found.y - unwarped.y) * (found.y - unwarped.y))
        #expect(moved.squareRoot() >= 4, "\(name): the light is at \(found)")
        #expect(frame[unwarped.x, unwarped.y].red < still[unwarped.x, unwarped.y].red / 4, "\(name)")
    }
}

@MainActor
@Test func outsideTheArtworkThereIsNoBeamLight() throws {
    // At an eye scale of 0.5 on a 300 x 300 target, s = 0.75 and the 200 x 200 field covers drawable
    // pixels 75 to 225 either way. A beam along the field's right edge, 2 source pixels inside it.
    let renderer = try beamRenderer()
    let edge = Spark(head: SIMD2(0.98, 0.6), tail: SIMD2(0.98, -0.6), size: 0.04, brightness: 1)
    let frame = try render(renderer, scene: beamScene([edge], strength: 1, eyeScale: 0.5), width: 300, height: 300)
    var beyond = 0
    var notBlack = 0
    for y in 0 ..< 300 {
        for x in 226 ..< 300 {
            beyond += 1
            if !frame[x, y].isBlack { notBlack += 1 }
        }
    }
    #expect(beyond > 0)
    #expect(notBlack == 0, "\(notBlack) of \(beyond) pixels beyond the field are lit")
    // Inside the field the beam is drawn.
    #expect(frame[223, 150].red > 100)
}

@MainActor
@Test func beamSegmentsBeyondTheCapAreIgnored() throws {
    let renderer = try beamRenderer()
    var generator = SeededGenerator(seed: 97)
    let segments = (0 ..< Renderer.beamSegmentLimit + 52).map { _ in
        let tail = SIMD2(generator.nextUnit() * 1.8 - 0.9, generator.nextUnit() * 1.8 - 0.9)
        let head = tail + SIMD2(generator.nextUnit() * 0.04 - 0.02, generator.nextUnit() * 0.04 - 0.02)
        return Spark(head: head, tail: tail, size: 0.01, brightness: generator.nextUnit())
    }
    let all = try render(renderer, scene: beamScene(segments), width: 200, height: 200)
    let capped = try render(renderer, scene: beamScene(Array(segments.prefix(Renderer.beamSegmentLimit))), width: 200, height: 200)
    #expect(all == capped)
    // The cap's last segments are drawn: fewer than the cap is another frame.
    let fewer = try render(renderer, scene: beamScene(Array(segments.prefix(Renderer.beamSegmentLimit - 48))), width: 200, height: 200)
    #expect(fewer != capped)
}

@MainActor
@Test func framesInFlightTogetherEachDrawTheirOwnBeams() throws {
    // Two targets, as two displays drawing in one frame, each with beams of its own, both encoded
    // before either is committed.
    let renderer = try beamRenderer()
    let first = beamScene([Spark(head: SIMD2(0.5, 0.25), tail: SIMD2(0.2, 0.1), size: 0.06, brightness: 0.8)])
    let second = beamScene([Spark(head: SIMD2(-0.5, -0.3), tail: SIMD2(-0.1, -0.6), size: 0.04, brightness: 1)])
    let alone = try [render(renderer, scene: first, width: 200, height: 200), render(renderer, scene: second, width: 240, height: 180)]
    #expect(renderer.beamBufferCount == 1)

    func makeTarget(width: Int, height: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgr10a2Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        return try #require(renderer.device.makeTexture(descriptor: descriptor))
    }
    let targets = try [makeTarget(width: 200, height: 200), makeTarget(width: 240, height: 180)]
    let commandBuffers = try [
        renderer.encodeFrame(scene: first, into: targets[0]),
        renderer.encodeFrame(scene: second, into: targets[1]),
    ]
    // Each frame in flight has a buffer of its own.
    #expect(renderer.beamBufferCount == 2)
    for commandBuffer in commandBuffers {
        commandBuffer.commit()
    }
    for commandBuffer in commandBuffers {
        commandBuffer.waitUntilCompleted()
        #expect(commandBuffer.status == .completed)
    }
    for (index, target) in targets.enumerated() {
        var pixels = [UInt32](repeating: 0, count: target.width * target.height)
        pixels.withUnsafeMutableBytes { buffer in
            target.getBytes(
                buffer.baseAddress!, bytesPerRow: target.width * 4,
                from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0
            )
        }
        #expect(Frame(width: target.width, height: target.height, pixels: pixels) == alone[index], "target \(index)")
    }
}
