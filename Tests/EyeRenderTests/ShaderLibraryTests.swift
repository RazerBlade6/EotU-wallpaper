import EyeRender
import Foundation
import Metal
import Testing

@Test func shaderSourcesAreBundled() throws {
    let directory = try #require(ShaderLibrary.sourceDirectory)
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
    #expect(files.contains("Fullscreen.metal"))
    #expect(files.contains("TestPattern.metal"))
    // Fullscreen.metal holds the include and the vertex output the test pattern relies on.
    #expect(ShaderLibrary.sourceFiles == ["Fullscreen.metal", "TestPattern.metal"])
}

@Test func bundledShadersCompile() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let library = try ShaderLibrary.makeLibrary(device: device)
    #expect(library.functionNames.contains("fullscreen_vertex"))
    #expect(library.functionNames.contains("test_pattern_fragment"))
}

@Test func brokenShaderSourceFailsToCompile() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    #expect(throws: (any Error).self) {
        try ShaderLibrary.compile(source: "this is not a shader", device: device)
    }
}
