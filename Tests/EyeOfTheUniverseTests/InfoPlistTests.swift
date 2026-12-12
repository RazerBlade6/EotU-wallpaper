import EyeCore
import Foundation
import Testing

@Test func infoPlistMatchesAppIdentity() throws {
    let root = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let url = root.appending(path: "support/Info.plist", directoryHint: .notDirectory)
    let data = try Data(contentsOf: url)
    let plist = try #require(
        try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    )

    #expect(plist["CFBundleIdentifier"] as? String == AppIdentity.bundleIdentifier)
    #expect(plist["CFBundleName"] as? String == AppIdentity.name)
    #expect(plist["CFBundleDisplayName"] as? String == AppIdentity.name)
    #expect(plist["CFBundleExecutable"] as? String == "EyeOfTheUniverse")
    #expect(plist["LSUIElement"] as? Bool == true)
    let usage = try #require(plist["NSAudioCaptureUsageDescription"] as? String)
    #expect(!usage.isEmpty)
}
