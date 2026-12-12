@testable import EyeOfTheUniverse
import Foundation
import Testing

@Test func instanceLockIsExclusiveUntilReleased() throws {
    let folder = FileManager.default.temporaryDirectory
        .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "instance.lock", directoryHint: .notDirectory)

    var first = try InstanceLock(at: url)
    #expect(first != nil)

    let second = try InstanceLock(at: url)
    #expect(second == nil)
    withExtendedLifetime(first) {}

    first = nil
    let third = try InstanceLock(at: url)
    #expect(third != nil)
}
