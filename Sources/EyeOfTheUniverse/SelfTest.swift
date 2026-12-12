import EyeRender
import Foundation
import Metal

enum SelfTest {
    /// Compiles the bundled shaders and returns the process exit status: 0 if they compiled, 1 if not.
    ///
    /// The source loader is a parameter so that tests can feed in a failing one.
    static func run(loadSource: () throws -> String = ShaderLibrary.loadSource) -> Int32 {
        do {
            guard let device = MTLCreateSystemDefaultDevice() else {
                return fail("no Metal device is available")
            }
            let source = try loadSource()

            let clock = ContinuousClock()
            let start = clock.now
            let library = try ShaderLibrary.compile(source: source, device: device)
            let elapsed = start.duration(to: clock.now)

            guard !library.functionNames.isEmpty else {
                return fail("the compiled shader library has no functions")
            }
            let milliseconds = String(format: "%.1f", elapsed / .milliseconds(1))
            print("selftest: passed (shaders compiled in \(milliseconds) ms)")
            return 0
        } catch {
            return fail((error as? ShaderLibraryError)?.description ?? error.localizedDescription)
        }
    }

    private static func fail(_ reason: String) -> Int32 {
        // Metal's compiler errors span several lines; keep the report to one.
        let line = reason.split(whereSeparator: \.isNewline).joined(separator: " ")
        FileHandle.standardError.write(Data("selftest: failed: \(line)\n".utf8))
        return 1
    }
}
