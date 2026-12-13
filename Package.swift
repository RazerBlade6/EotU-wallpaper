// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "EyeOfTheUniverse",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "EyeCore"),
        .target(
            name: "EyeRender",
            dependencies: ["EyeCore"],
            resources: [.copy("Shaders")]
        ),
        .executableTarget(
            name: "EyeOfTheUniverse",
            dependencies: ["EyeCore", "EyeRender"],
            resources: [.copy("Resources")]
        ),
        .testTarget(name: "EyeCoreTests", dependencies: ["EyeCore"]),
        .testTarget(name: "EyeRenderTests", dependencies: ["EyeRender"]),
        .testTarget(name: "EyeOfTheUniverseTests", dependencies: ["EyeOfTheUniverse"]),
    ],
    swiftLanguageModes: [.v6]
)
