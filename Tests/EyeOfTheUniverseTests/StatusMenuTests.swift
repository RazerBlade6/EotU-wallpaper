import AppKit
@testable import EyeOfTheUniverse
import Testing

@MainActor
@Test func statusMenuHasOnlyQuit() throws {
    let menu = StatusMenu.makeMenu()
    #expect(menu.items.count == 1)

    let quit = try #require(menu.items.first)
    #expect(quit.title == "Quit Eye of the Universe")
    #expect(quit.action == #selector(NSApplication.terminate(_:)))
    #expect(quit.keyEquivalent == "q")
    #expect(quit.keyEquivalentModifierMask == .command)
}
