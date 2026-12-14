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
    /// The eye's coverage of pixel (x, y) when it is drawn in `colour`, measured from the blue
    /// channel: the channel decoded to linear light, over the colour's own blue in linear light.
    func coverage(x: Int, y: Int, of colour: SIMD3<Float>) -> Double {
        Double(SceneUniforms.decode(Float(self[x, y].blue) / 1023)) / Double(SceneUniforms.decode(colour.z))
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
    #expect(MemoryLayout<SceneUniforms>.size == 64)
    #expect(MemoryLayout<SceneUniforms>.stride == 64)
    #expect(MemoryLayout<SceneUniforms>.alignment == 16)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.resolution) == 0)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.artCentre) == 8)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.artSize) == 16)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.pixelsPerUnit) == 24)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.unitsPerSourcePixel) == 28)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.edgeSamples) == 32)
    #expect(MemoryLayout<SceneUniforms>.offset(of: \.colour) == 48)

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
        "pixelsPerUnit": 24, "unitsPerSourcePixel": 28, "edgeSamples": 32, "colour": 48,
    ])
}

@Test func uniformsMapHalfTheShorterSideToOneUnit() {
    let scene = SceneState(eyeScale: 0.5, colour: SIMD3(0.2, 0.5, 0.9))
    let linear = SIMD4(SceneUniforms.decode(0.2), SceneUniforms.decode(0.5), SceneUniforms.decode(0.9), 1)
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
            colour: linear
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
    let colours: [SIMD3<Float>] = [SIMD3(0.4, 4.0 / 15.0, 2.0 / 3.0), SIMD3(0.2, 0.5, 0.9), SIMD3(1, 1, 1)]
    for colour in colours {
        let frame = try render(renderer, scene: SceneState(eyeScale: 0.5, colour: colour), width: 128, height: 96)
        // The disc's centre, 24 pixels inside its edge, and a corner, 40 pixels outside it.
        #expect(frame[64, 48].has(colour), "\(colour): \(frame[64, 48])")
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
