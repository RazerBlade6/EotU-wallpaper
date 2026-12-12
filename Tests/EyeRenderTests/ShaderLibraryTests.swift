import EyeRender
import Foundation
import Testing

@Test func shaderSourcesAreBundled() throws {
    let directory = try #require(ShaderLibrary.sourceDirectory)
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
    #expect(files.contains("Fullscreen.metal"))
}
