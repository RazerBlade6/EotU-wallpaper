import EyeRender
import Foundation
import Metal
import Testing

@Test func shaderSourcesAreBundled() throws {
    let directory = try #require(ShaderLibrary.sourceDirectory)
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
    for name in ShaderLibrary.sourceFiles {
        #expect(files.contains(name), "\(name) is not bundled")
    }
    // Fullscreen.metal holds the include and the vertex output the others rely on, Scene.metal the
    // uniforms and helpers every pass shares, Warp.metal the warp that Eye.metal reads the eye
    // through, and Light.metal, Rays.metal, Sparks.metal and Composite.metal the four passes that
    // draw it.
    #expect(ShaderLibrary.sourceFiles == [
        "Fullscreen.metal", "Scene.metal", "Warp.metal", "Eye.metal", "Light.metal", "Rays.metal", "Sparks.metal",
        "Composite.metal",
    ])
}

@Test func bundledShadersCompile() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let library = try ShaderLibrary.makeLibrary(device: device)
    #expect(library.functionNames.contains("fullscreen_vertex"))
    #expect(library.functionNames.contains("composite_fragment"))
    #expect(library.functionNames.contains("light_fragment"))
    #expect(library.functionNames.contains("rays_fragment"))
    #expect(library.functionNames.contains("spark_vertex"))
    #expect(library.functionNames.contains("spark_fragment"))
}

@Test func brokenShaderSourceFailsToCompile() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    #expect(throws: (any Error).self) {
        try ShaderLibrary.compile(source: "this is not a shader", device: device)
    }
}
