import AppKit
@testable import EyeOfTheUniverse
import Testing

@MainActor
private func makeStatusMenu(tap: FakeTap = FakeTap()) -> StatusMenu {
    StatusMenu(listening: ListeningController(tap: tap, printsStats: false))
}

@MainActor
@Test func statusMenuHasListeningSeparatorAndQuit() throws {
    let statusMenu = makeStatusMenu()
    let menu = statusMenu.menu
    #expect(menu.items.count == 3)

    let listening = try #require(menu.items.first)
    #expect(listening === statusMenu.listeningItem)
    #expect(listening.title == "Start Listening")
    #expect(listening.action == #selector(StatusMenu.toggleListening(_:)))
    #expect(listening.target === statusMenu)

    #expect(menu.items[1].isSeparatorItem)

    let quit = try #require(menu.items.last)
    #expect(quit.title == "Quit Eye of the Universe")
    #expect(quit.action == #selector(NSApplication.terminate(_:)))
    #expect(quit.keyEquivalent == "q")
    #expect(quit.keyEquivalentModifierMask == .command)
}

@MainActor
@Test func listeningItemFollowsTheTap() {
    let tap = FakeTap()
    let statusMenu = makeStatusMenu(tap: tap)

    statusMenu.toggleListening(statusMenu.listeningItem)
    #expect(tap.isRunning)
    #expect(statusMenu.listeningItem.title == "Stop Listening")

    statusMenu.toggleListening(statusMenu.listeningItem)
    #expect(!tap.isRunning)
    #expect(statusMenu.listeningItem.title == "Start Listening")
    #expect(tap.startCalls == 1)
    #expect(tap.stopCalls == 1)
}

@MainActor
@Test func failedStartKeepsStartListening() {
    let tap = FakeTap()
    tap.failure = .coreAudio(.startDevice, -50)
    let statusMenu = makeStatusMenu(tap: tap)

    statusMenu.toggleListening(statusMenu.listeningItem)
    #expect(!tap.isRunning)
    #expect(tap.startCalls == 1)
    #expect(statusMenu.listeningItem.title == "Start Listening")
}
