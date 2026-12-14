import EyeCore
import EyeRender
import Foundation
import Metal

enum SelfTest {
    /// Compiles the bundled shaders and builds the pipelines of all four passes, the composite
    /// pipeline for the drawable format and the light, ray and spark passes' own, then makes the
    /// distance field texture from the stencil. Returns the process exit status:
    /// 0 if every step succeeded, 1 if not.
    ///
    /// The source and stencil loaders are parameters so that tests can feed in failing or wrong
    /// ones. Whatever the stencil loader returns is checked with `EyeStencil.validate`.
    static func run(
        loadSource: () throws -> String = ShaderLibrary.loadSource,
        loadStencil: () throws -> AlphaMask = EyeStencil.loadMask
    ) -> Int32 {
        do {
            guard let device = MTLCreateSystemDefaultDevice() else {
                return fail("no Metal device is available")
            }
            let source = try loadSource()

            let clock = ContinuousClock()
            let start = clock.now
            let library = try ShaderLibrary.compile(source: source, device: device)
            let compiled = start.duration(to: clock.now)

            guard !library.functionNames.isEmpty else {
                return fail("the compiled shader library has no functions")
            }
            // Outside the timed section: the printed time is the compilation alone.
            _ = try Renderer.makePipeline(device: device, library: library, pixelFormat: MetalView.pixelFormat)
            _ = try Renderer.makeLightPipeline(device: device, library: library)
            _ = try Renderer.makeRayPipeline(device: device, library: library)
            _ = try Renderer.makeSparkPipeline(device: device, library: library)

            // The same build the app runs at launch, which times the decode and the transform itself.
            let stencil = try EyeStencil.makeField(loadMask: loadStencil)
            let textureStart = clock.now
            _ = try DistanceFieldTexture.make(from: stencil.field, device: device)
            let texture = textureStart.duration(to: clock.now)

            let decode = stencil.decode
            let transform = stencil.transform
            print(
                "selftest: passed (shaders compiled in \(milliseconds(compiled)) ms; "
                    + "distance field made in \(milliseconds(decode + transform + texture)) ms: "
                    + "decode \(milliseconds(decode)), transform \(milliseconds(transform)), "
                    + "texture \(milliseconds(texture)))"
            )
            return 0
        } catch {
            return fail(
                (error as? ShaderLibraryError)?.description
                    ?? (error as? RendererError)?.description
                    ?? (error as? AlphaMaskError)?.description
                    ?? (error as? EyeStencilError)?.description
                    ?? (error as? DistanceFieldTextureError)?.description
                    ?? error.localizedDescription
            )
        }
    }

    private static func milliseconds(_ duration: Duration) -> String {
        String(format: "%.1f", duration / .milliseconds(1))
    }

    private static func fail(_ reason: String) -> Int32 {
        // Metal's compiler errors span several lines; keep the report to one.
        let line = reason.split(whereSeparator: \.isNewline).joined(separator: " ")
        FileHandle.standardError.write(Data("selftest: failed: \(line)\n".utf8))
        return 1
    }
}
