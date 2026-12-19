import Foundation
import Metal

public enum ShaderLibraryError: Error, CustomStringConvertible {
    case missingSourceDirectory
    case missingSourceFile(String)

    public var description: String {
        switch self {
        case .missingSourceDirectory:
            "the bundled Shaders folder is missing"
        case .missingSourceFile(let name):
            "the bundled shader file \(name) is missing"
        }
    }
}

public enum ShaderLibrary {
    /// The bundled folder of `.metal` source files, compiled at runtime rather than at build time.
    public static var sourceDirectory: URL? {
        Bundle.module.url(forResource: "Shaders", withExtension: nil)
    }

    /// The shader files, in the order they are joined. Runtime compilation cannot `#include`
    /// other project files, so the sources are concatenated into one in this order instead: the
    /// include and the vertex stage, what every pass shares, the warp, the eye that is read through
    /// it, then the passes: the light pass, the ray pass, the spark pass and the beam pass, which share
    /// a file, and the composite pass.
    public static let sourceFiles: [String] = [
        "Fullscreen.metal", "Scene.metal", "Warp.metal", "Eye.metal", "Light.metal", "Rays.metal",
        "Sparks.metal", "Composite.metal",
    ]

    /// Reads every file in `sourceFiles` and joins them into a single source string.
    public static func loadSource() throws -> String {
        guard let directory = sourceDirectory else {
            throw ShaderLibraryError.missingSourceDirectory
        }
        return try sourceFiles.map { name in
            let url = directory.appending(path: name, directoryHint: .notDirectory)
            guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
                throw ShaderLibraryError.missingSourceFile(name)
            }
            return try String(contentsOf: url, encoding: .utf8)
        }.joined(separator: "\n")
    }

    public static func compile(source: String, device: any MTLDevice) throws -> any MTLLibrary {
        try device.makeLibrary(source: source, options: nil)
    }

    public static func makeLibrary(device: any MTLDevice) throws -> any MTLLibrary {
        try compile(source: loadSource(), device: device)
    }
}
