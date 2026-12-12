import Foundation

public enum ShaderLibrary {
    /// The bundled folder of `.metal` source files, compiled at runtime rather than at build time.
    public static var sourceDirectory: URL? {
        Bundle.module.url(forResource: "Shaders", withExtension: nil)
    }
}
