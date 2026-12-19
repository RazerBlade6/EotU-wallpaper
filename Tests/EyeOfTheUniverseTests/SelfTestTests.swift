@testable import EyeOfTheUniverse
import EyeCore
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

@Test func selfTestFailsWhenTheCompositePipelineCannotBeBuilt() throws {
    // Compiles, but has no composite_fragment, so only the pipeline step can fail.
    let directory = try #require(ShaderLibrary.sourceDirectory)
    let fullscreenOnly = try String(
        contentsOf: directory.appending(path: "Fullscreen.metal", directoryHint: .notDirectory),
        encoding: .utf8
    )
    #expect(SelfTest.run(loadSource: { fullscreenOnly }) == 1)
}

@Test func selfTestFailsWhenTheLightOrRayPipelineCannotBeBuilt() throws {
    // Every file but one of the two half-resolution passes': the rest compiles and the composite
    // pipeline builds, so only the missing pass's pipeline can fail.
    let directory = try #require(ShaderLibrary.sourceDirectory)
    for missing in ["Light.metal", "Rays.metal"] {
        let source = try ShaderLibrary.sourceFiles.filter { $0 != missing }.map { name in
            try String(contentsOf: directory.appending(path: name, directoryHint: .notDirectory), encoding: .utf8)
        }.joined(separator: "\n")
        #expect(SelfTest.run(loadSource: { source }) == 1, "without \(missing)")
    }
}

@Test func selfTestFailsWhenTheStencilCannotBeLoaded() {
    #expect(SelfTest.run(loadStencil: { throw LoaderFailure() }) == 1)
}

@Test func selfTestFailsOnAStencilOfTheWrongSize() {
    let mask = AlphaMask(width: EyeArt.width - 1, height: EyeArt.height, coverage: stencilCoverage(width: EyeArt.width - 1))
    #expect(SelfTest.run(loadStencil: { mask }) == 1)
}

@Test func selfTestFailsOnABlankStencil() {
    let count = EyeArt.width * EyeArt.height
    let mask = AlphaMask(width: EyeArt.width, height: EyeArt.height, coverage: [UInt8](repeating: 0, count: count))
    #expect(SelfTest.run(loadStencil: { mask }) == 1)
}

/// Coverage with an edge in it, half covered and half not, so only the size can be wrong.
private func stencilCoverage(width: Int) -> [UInt8] {
    (0 ..< width * EyeArt.height).map { $0 % width < width / 2 ? 255 : 0 }
}

@Test func selfTestFailsWhenTheSparkPipelineCannotBeBuilt() throws {
    // Every file but the spark pass's: the rest compiles and the other pipelines build, so only the
    // spark pass's pipeline can fail.
    let directory = try #require(ShaderLibrary.sourceDirectory)
    let source = try ShaderLibrary.sourceFiles.filter { $0 != "Sparks.metal" }.map { name in
        try String(contentsOf: directory.appending(path: name, directoryHint: .notDirectory), encoding: .utf8)
    }.joined(separator: "\n")
    #expect(SelfTest.run(loadSource: { source }) == 1)
}

@Test func selfTestsPassedLineHasTheAgreedShape() {
    let line = SelfTest.passedLine(
        compiled: .milliseconds(0.4),
        decode: .milliseconds(9.9),
        transform: .milliseconds(16.8),
        texture: .milliseconds(1.3),
        routes: 48
    )
    #expect(line == "selftest: passed (shaders compiled in 0.4 ms; distance field made in 28.0 ms: "
        + "decode 9.9, transform 16.8, texture 1.3; 48 maze routes loaded)")
}

@Test func selfTestFailsWhenTheMazeRoutesAreMissing() {
    #expect(SelfTest.run(loadMazeRoutes: { throw EyeStencilError.missingMazeRoutes }) == 1)
}

@Test func selfTestFailsWhenTheMazeRoutesDoNotDecode() {
    #expect(SelfTest.run(loadMazeRoutes: { try MazeRouteFile.decode(Data("not a routes file".utf8)) }) == 1)
}
