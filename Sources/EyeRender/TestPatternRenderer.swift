import Foundation
import Metal

/// The test pattern's uniforms. The layout must match `TestPatternUniforms` in `TestPattern.metal`:
/// `time` at offset 0 and `resolution` at offset 8 (`SIMD2<Float>`, like `float2`, is 8-byte aligned),
/// 16 bytes in all.
public struct TestPatternUniforms: Equatable, Sendable {
    /// Seconds, wrapped to the orbit period.
    public var time: Float
    /// Drawable size in pixels.
    public var resolution: SIMD2<Float>

    public init(time: Float, resolution: SIMD2<Float>) {
        self.time = time
        self.resolution = resolution
    }
}

public enum TestPatternRendererError: Error, CustomStringConvertible {
    case noCommandQueue
    case missingFunction(String)
    case noCommandBuffer
    case noRenderEncoder

    public var description: String {
        switch self {
        case .noCommandQueue:
            "could not create a Metal command queue"
        case .missingFunction(let name):
            "the shader library has no function named \(name)"
        case .noCommandBuffer:
            "could not create a Metal command buffer"
        case .noRenderEncoder:
            "could not create a Metal render command encoder"
        }
    }
}

/// Draws a moving test pattern: a dim violet glow, an orbiting dot, and dithering on the right half.
///
/// Temporary: it exists to check frame pacing, the 10-bit drawable and shader compile time
/// (platform checks 7, 11 and 12), and the real renderer replaces it at M4.
/// One instance serves every display: pipelines are cached per pixel format.
@MainActor
public final class TestPatternRenderer {
    /// Seconds for one revolution of the dot. The time uniform is wrapped to it on the CPU,
    /// so the `Float` stays precise however long the app runs.
    public nonisolated static let orbitPeriod: Double = 4

    public nonisolated static let vertexFunctionName = "fullscreen_vertex"
    public nonisolated static let fragmentFunctionName = "test_pattern_fragment"

    public let device: any MTLDevice
    private let library: any MTLLibrary
    private let commandQueue: any MTLCommandQueue
    private var pipelines: [MTLPixelFormat: any MTLRenderPipelineState] = [:]

    /// Uses an already compiled library, so callers that compile it themselves do not compile twice.
    public init(device: any MTLDevice, library: any MTLLibrary) throws {
        guard let queue = device.makeCommandQueue() else {
            throw TestPatternRendererError.noCommandQueue
        }
        self.device = device
        self.library = library
        commandQueue = queue
    }

    /// Compiles the bundled shader sources.
    public convenience init(device: any MTLDevice) throws {
        try self.init(device: device, library: ShaderLibrary.makeLibrary(device: device))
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

    /// Builds the test pattern pipeline without a renderer, for callers off the main actor.
    public nonisolated static func makePipeline(
        device: any MTLDevice,
        library: any MTLLibrary,
        pixelFormat: MTLPixelFormat
    ) throws -> any MTLRenderPipelineState {
        guard let vertex = library.makeFunction(name: vertexFunctionName) else {
            throw TestPatternRendererError.missingFunction(vertexFunctionName)
        }
        guard let fragment = library.makeFunction(name: fragmentFunctionName) else {
            throw TestPatternRendererError.missingFunction(fragmentFunctionName)
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "Test pattern"
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// The uniforms for `time` seconds since the start, on a target of `width` x `height` pixels.
    /// The time stays a `Double` until here.
    public nonisolated static func uniforms(time: Double, width: Int, height: Int) -> TestPatternUniforms {
        var wrapped = time.truncatingRemainder(dividingBy: orbitPeriod)
        if wrapped < 0 { wrapped += orbitPeriod }
        return TestPatternUniforms(time: Float(wrapped), resolution: SIMD2(Float(width), Float(height)))
    }

    /// Encodes one frame of the pattern at `time` seconds since the start into `texture`.
    ///
    /// Returns the command buffer uncommitted, so the caller can present a drawable and commit.
    public func encodeFrame(time: Double, into texture: any MTLTexture) throws -> any MTLCommandBuffer {
        let pipeline = try preparePipeline(for: texture.pixelFormat)
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw TestPatternRendererError.noCommandBuffer
        }
        commandBuffer.label = "Test pattern frame"

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw TestPatternRendererError.noRenderEncoder
        }

        var uniforms = Self.uniforms(time: time, width: texture.width, height: texture.height)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<TestPatternUniforms>.stride, index: 0)
        // One triangle covering the viewport, generated in the vertex shader.
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return commandBuffer
    }
}
