# Build tools: Command Line Tools only

The project builds, tests, bundles and signs with the Command Line Tools already installed; full Xcode is not required. A spike on this Mac (Swift 6.4, macOS 27.0 SDK) proved the whole path works. Rejected: installing full Xcode.

## Consequences

- Swift Package Manager is the build system, with a script that assembles the `.app` bundle.
- There is no Metal shader compiler, so shaders are shipped as source and compiled at launch.
- XCTest is unavailable; tests use Swift Testing.
- No Metal debugger or Instruments: visual bugs are found by eye and performance is measured in-app.
- Xcode can be added later without a redesign.
- A swiftly-managed Swift 6.4.3 toolchain was installed during planning (outside the planner session), and `.swift-version` in the project root pins it. The spike was re-run with it: build, shader self-test and `swift test` all pass. Either `swift` may be used; it still relies on the Command Line Tools SDKs and still has no Xcode-only tools.
