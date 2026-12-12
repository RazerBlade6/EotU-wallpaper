@testable import EyeOfTheUniverse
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
