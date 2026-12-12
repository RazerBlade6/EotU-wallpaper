@testable import EyeOfTheUniverse
import EyeRender
import Foundation
import Testing

private struct LoaderFailure: Error {}

@Test func selfTestPassesWithBundledShaders() {
    #expect(SelfTest.run() == 0)
}

@Test func selfTestFailsOnBrokenShaderSource() {
    #expect(SelfTest.run(loadSource: { "this is not a shader" }) == 1)
}

@Test func selfTestFailsWhenSourceCannotBeLoaded() {
    #expect(SelfTest.run(loadSource: { throw LoaderFailure() }) == 1)
}

@Test func selfTestFailsWhenTheTestPatternPipelineCannotBeBuilt() throws {
    // Compiles, but has no test_pattern_fragment, so only the pipeline step can fail.
    let directory = try #require(ShaderLibrary.sourceDirectory)
    let fullscreenOnly = try String(
        contentsOf: directory.appending(path: "Fullscreen.metal", directoryHint: .notDirectory),
        encoding: .utf8
    )
    #expect(SelfTest.run(loadSource: { fullscreenOnly }) == 1)
}
