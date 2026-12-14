import EyeCore
import Foundation
import Metal

/// The scene's uniforms, as every pass reads them. The layout must match `SceneUniforms` in
/// `Scene.metal`: `resolution` at offset 0, `artCentre` at 8, `artSize` at 16 (`SIMD2<Float>`, like
/// `float2`, is 8-byte aligned), `pixelsPerUnit` at 24, `unitsPerSourcePixel` at 28, `edgeSamples`
/// at 32 and `colour` at 48 (`SIMD4<Float>`, like `float4`, is 16-byte aligned), 64 bytes in all.
public struct SceneUniforms: Equatable, Sendable {
    /// The drawable's size in pixels.
    public var resolution: SIMD2<Float>
    /// The eye's centre in source pixels.
    public var artCentre: SIMD2<Float>
    /// The distance field's size in source pixels.
    public var artSize: SIMD2<Float>
    /// Drawable pixels per scene unit.
    public var pixelsPerUnit: Float
    /// Scene units per source pixel.
    public var unitsPerSourcePixel: Float
    /// How many taps across and down the edge's coverage is supersampled with, from
    /// `edgeSamples(pixelsPerSourcePixel:)`.
    public var edgeSamples: UInt32
    /// The eye's colour in linear light, red, green and blue; the fourth value is unused.
    public var colour: SIMD4<Float>

    public init(
        resolution: SIMD2<Float>,
        artCentre: SIMD2<Float>,
        artSize: SIMD2<Float>,
        pixelsPerUnit: Float,
        unitsPerSourcePixel: Float,
        edgeSamples: UInt32,
        colour: SIMD4<Float>
    ) {
        self.resolution = resolution
        self.artCentre = artCentre
        self.artSize = artSize
        self.pixelsPerUnit = pixelsPerUnit
        self.unitsPerSourcePixel = unitsPerSourcePixel
        self.edgeSamples = edgeSamples
        self.colour = colour
    }

    /// The uniforms for drawing `scene` from a field laid out as `geometry`, on a target of `width` x
    /// `height` pixels.
    ///
    /// One scene unit is half the target's shorter side, and the eye's radius in source pixels is
    /// `scene.eyeScale` scene units, so every display shows the eye at the same relative size. The
    /// scene's colour is gamma-encoded; the uniforms carry it in linear light, where the composite
    /// pass blends.
    public init(scene: SceneState, geometry: ArtGeometry, width: Int, height: Int) {
        let pixelsPerUnit = 0.5 * Float(min(width, height))
        let unitsPerSourcePixel = scene.eyeScale / geometry.radius
        self.init(
            resolution: SIMD2(Float(width), Float(height)),
            artCentre: geometry.centre,
            artSize: SIMD2(Float(geometry.width), Float(geometry.height)),
            pixelsPerUnit: pixelsPerUnit,
            unitsPerSourcePixel: unitsPerSourcePixel,
            edgeSamples: Self.edgeSamples(pixelsPerSourcePixel: pixelsPerUnit * unitsPerSourcePixel),
            colour: SIMD4(
                Self.decode(scene.colour.x),
                Self.decode(scene.colour.y),
                Self.decode(scene.colour.z),
                1
            )
        )
    }

    /// How many taps across and down the edge's coverage takes in each pixel, when a source pixel
    /// is drawn `pixelsPerSourcePixel` drawable pixels wide.
    ///
    /// Drawn at the artwork's size or larger, one tap per pixel sees every part of the eye. Drawn
    /// smaller, one tap misses spikes thinner than a pixel, so the pixel is sampled on an N x N grid
    /// with N = ceil(1 / s), which puts the taps no further apart than a source pixel; four is the
    /// most, which the eye only needs when it is drawn under a third of its size.
    public static func edgeSamples(pixelsPerSourcePixel s: Float) -> UInt32 {
        // Not a positive number: there is no sensible size, so take the most careful grid.
        guard s > 0 else { return 4 }
        return UInt32(min(max((1 / s).rounded(.up), 1), 4))
    }

    /// A channel decoded from the sRGB transfer function to linear light, both from 0 to 1. Display
    /// P3 uses the same transfer function as sRGB.
    public static func decode(_ encoded: Float) -> Float {
        encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
    }
}

public enum RendererError: Error, CustomStringConvertible {
    case noCommandQueue
    case noSamplerState
    case missingFunction(String)
    case wrongDistanceFieldFormat(MTLPixelFormat)
    case wrongDistanceFieldSize(width: Int, height: Int, expectedWidth: Int, expectedHeight: Int)
    case noCommandBuffer
    case noRenderEncoder

    public var description: String {
        switch self {
        case .noCommandQueue:
            "could not create a Metal command queue"
        case .noSamplerState:
            "could not create a Metal sampler state"
        case .missingFunction(let name):
            "the shader library has no function named \(name)"
        case .wrongDistanceFieldFormat(let format):
            "the distance field texture has pixel format \(format.rawValue), not r16Float"
        case .wrongDistanceFieldSize(let width, let height, let expectedWidth, let expectedHeight):
            "the distance field texture is \(width) x \(height) pixels, not \(expectedWidth) x \(expectedHeight)"
        case .noCommandBuffer:
            "could not create a Metal command buffer"
        case .noRenderEncoder:
            "could not create a Metal render command encoder"
        }
    }
}

/// Draws the scene: one composite pass into the target, reading the eye's distance field.
///
/// One instance serves every display: pipelines are cached per pixel format, and the field and its
/// sampler are shared. The field is made in the background and arrives after the renderer; until it
/// does, every frame is black.
@MainActor
public final class Renderer {
    public nonisolated static let vertexFunctionName = "fullscreen_vertex"
    public nonisolated static let fragmentFunctionName = "composite_fragment"

    public let device: any MTLDevice
    /// Where the eye sits in the distance field, and how big it is.
    public let geometry: ArtGeometry
    private let library: any MTLLibrary
    private let commandQueue: any MTLCommandQueue
    private let sampler: any MTLSamplerState
    private var pipelines: [MTLPixelFormat: any MTLRenderPipelineState] = [:]
    private var distanceField: (any MTLTexture)?

    /// Whether the distance field has arrived; until it has, frames are black.
    public var hasDistanceField: Bool { distanceField != nil }

    /// Uses an already compiled library, so callers that compile it themselves do not compile twice.
    public init(device: any MTLDevice, library: any MTLLibrary, geometry: ArtGeometry = EyeArt.geometry) throws {
        guard let queue = device.makeCommandQueue() else {
            throw RendererError.noCommandQueue
        }
        // Linear filtering places the edge between texels. Clamping repeats the field's border
        // beyond the artwork, which is empty, rather than wrapping the opposite edge round.
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        samplerDescriptor.label = "Distance field"
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else {
            throw RendererError.noSamplerState
        }
        self.device = device
        self.library = library
        self.geometry = geometry
        commandQueue = queue
        self.sampler = sampler
    }

    /// Compiles the bundled shader sources.
    public convenience init(device: any MTLDevice, geometry: ArtGeometry = EyeArt.geometry) throws {
        try self.init(device: device, library: ShaderLibrary.makeLibrary(device: device), geometry: geometry)
    }

    /// Gives the renderer its distance field: an `r16Float` texture of the geometry's size, as
    /// `DistanceFieldTexture` makes it. Frames drawn from now on show the eye.
    public func setDistanceField(_ texture: any MTLTexture) throws {
        guard texture.pixelFormat == DistanceFieldTexture.pixelFormat else {
            throw RendererError.wrongDistanceFieldFormat(texture.pixelFormat)
        }
        guard texture.width == geometry.width, texture.height == geometry.height else {
            throw RendererError.wrongDistanceFieldSize(
                width: texture.width,
                height: texture.height,
                expectedWidth: geometry.width,
                expectedHeight: geometry.height
            )
        }
        distanceField = texture
    }

    /// Builds the pipeline for `pixelFormat`, or returns the cached one.
    @discardableResult
    public func preparePipeline(for pixelFormat: MTLPixelFormat) throws -> any MTLRenderPipelineState {
        if let pipeline = pipelines[pixelFormat] {
            return pipeline
        }
        let pipeline = try Self.makePipeline(device: device, library: library, pixelFormat: pixelFormat)
        pipelines[pixelFormat] = pipeline
        return pipeline
    }

    /// Builds the composite pipeline without a renderer, for callers off the main actor.
    public nonisolated static func makePipeline(
        device: any MTLDevice,
        library: any MTLLibrary,
        pixelFormat: MTLPixelFormat
    ) throws -> any MTLRenderPipelineState {
        guard let vertex = library.makeFunction(name: vertexFunctionName) else {
            throw RendererError.missingFunction(vertexFunctionName)
        }
        guard let fragment = library.makeFunction(name: fragmentFunctionName) else {
            throw RendererError.missingFunction(fragmentFunctionName)
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "Composite"
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// Encodes one frame of `scene` into `texture`.
    ///
    /// The pass clears to opaque black, so a frame without the distance field is black. Returns the
    /// command buffer uncommitted, so the caller can present a drawable and commit.
    public func encodeFrame(scene: SceneState, into texture: any MTLTexture) throws -> any MTLCommandBuffer {
        let pipeline = try preparePipeline(for: texture.pixelFormat)
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw RendererError.noCommandBuffer
        }
        commandBuffer.label = "Scene frame"

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw RendererError.noRenderEncoder
        }
        encoder.label = "Composite"

        if let distanceField {
            var uniforms = SceneUniforms(
                scene: scene,
                geometry: geometry,
                width: texture.width,
                height: texture.height
            )
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
            encoder.setFragmentTexture(distanceField, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            // One triangle covering the viewport, generated in the vertex shader.
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        return commandBuffer
    }
}
