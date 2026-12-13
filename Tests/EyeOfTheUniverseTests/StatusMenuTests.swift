import AppKit
@testable import EyeOfTheUniverse
import Testing

@MainActor
private func makeStatusMenu(tap: FakeTap = FakeTap()) -> StatusMenu {
    StatusMenu(listening: ListeningController(tap: tap, printsStats: false), loginItem: makeLoginItem())
}

@MainActor
@Test func statusMenuHasListeningStartAtLoginAndQuit() throws {
    let statusMenu = makeStatusMenu()
    let menu = statusMenu.menu
    #expect(menu.items.count == 6)

    let listening = try #require(menu.items.first)
    #expect(listening === statusMenu.listeningItem)
    #expect(listening.title == "Start Listening")
    #expect(listening.action == #selector(StatusMenu.toggleListening(_:)))
    #expect(listening.target === statusMenu)

    #expect(menu.items[1].isSeparatorItem)
    #expect(menu.items[2] === statusMenu.startAtLoginItem)
    #expect(menu.items[3] === statusMenu.startAtLoginHintItem)
    #expect(menu.items[4].isSeparatorItem)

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

@MainActor
@Test func listeningItemIsRefreshedWhenTheMenuOpens() {
    let tap = FakeTap()
    var scheduled: [@MainActor () -> Void] = []
    let listening = ListeningController(tap: tap, printsStats: false, schedule: { _, work in scheduled.append(work) })
    let statusMenu = StatusMenu(listening: listening, loginItem: makeLoginItem())
    #expect(statusMenu.menu.delegate === statusMenu)

    statusMenu.toggleListening(statusMenu.listeningItem)
    #expect(statusMenu.listeningItem.title == "Stop Listening")

    // A rebuild that fails, and whose retry fails too, stops listening with no menu action.
    listening.handle(.wokeFromSleep)
    tap.failure = .coreAudio(.createTap, -50)
    scheduled.removeFirst()()
    scheduled.removeFirst()()
    #expect(!listening.isListening)
    #expect(statusMenu.listeningItem.title == "Stop Listening")

    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(statusMenu.listeningItem.title == "Start Listening")
}

// MARK: - Start at Login

/// A login item controller over a fake service; nothing here touches the real login items.
@MainActor
private func makeLoginItem(
    service: FakeLoginItemService = FakeLoginItemService(),
    isEligibleLocation: Bool = true
) -> LoginItemController {
    LoginItemController(service: service, isEligibleLocation: isEligibleLocation, printsStats: false)
}

@MainActor
private func makeStatusMenu(service: FakeLoginItemService, isEligibleLocation: Bool = true) -> StatusMenu {
    StatusMenu(
        listening: ListeningController(tap: FakeTap(), printsStats: false),
        loginItem: makeLoginItem(service: service, isEligibleLocation: isEligibleLocation)
    )
}

/// What the Start at Login items show, in one value so each state is compared whole.
private struct StartAtLoginLook: Equatable {
    var title: String
    var checked: Bool
    var enabled: Bool
    var hintShown: Bool
}

@MainActor
private func look(_ statusMenu: StatusMenu) -> StartAtLoginLook {
    StartAtLoginLook(
        title: statusMenu.startAtLoginItem.title,
        checked: statusMenu.startAtLoginItem.state == .on,
        enabled: statusMenu.startAtLoginItem.isEnabled,
        hintShown: !statusMenu.startAtLoginHintItem.isHidden
    )
}

private let offLook = StartAtLoginLook(title: "Start at Login", checked: false, enabled: true, hintShown: false)
private let onLook = StartAtLoginLook(title: "Start at Login", checked: true, enabled: true, hintShown: false)
private let needsApprovalLook = StartAtLoginLook(
    title: "Start at Login (Needs Approval…)", checked: false, enabled: true, hintShown: false
)
private let unavailableLook = StartAtLoginLook(title: "Start at Login", checked: false, enabled: false, hintShown: true)

@MainActor
@Test func startAtLoginItemsAreBuiltAsDescribed() {
    let statusMenu = makeStatusMenu(service: FakeLoginItemService())
    let item = statusMenu.startAtLoginItem
    #expect(item.action == #selector(StatusMenu.toggleStartAtLogin(_:)))
    #expect(item.target === statusMenu)
    #expect(item.keyEquivalent == "")

    let hint = statusMenu.startAtLoginHintItem
    #expect(hint.title == "Move the app to the Applications folder to use this")
    #expect(hint.action == nil)
    #expect(!hint.isEnabled)
}

@MainActor
@Test func startAtLoginItemsShowEachState() {
    #expect(look(makeStatusMenu(service: FakeLoginItemService(status: .notRegistered))) == offLook)
    #expect(look(makeStatusMenu(service: FakeLoginItemService(status: .notFound))) == offLook)
    #expect(look(makeStatusMenu(service: FakeLoginItemService(status: .enabled))) == onLook)
    #expect(look(makeStatusMenu(service: FakeLoginItemService(status: .requiresApproval))) == needsApprovalLook)
    for status in [LoginItemStatus.notRegistered, .enabled, .requiresApproval, .notFound] {
        let statusMenu = makeStatusMenu(service: FakeLoginItemService(status: status), isEligibleLocation: false)
        #expect(look(statusMenu) == unavailableLook)
    }
}

/// The menu enables its items by hand, so nothing but the Start at Login item's state can
/// disable an item: the listening item and Quit stay enabled in every state.
@MainActor
@Test func onlyStartAtLoginAndItsHintAreEverDisabled() throws {
    let cases: [(LoginItemStatus, Bool)] = [
        (.notRegistered, true), (.enabled, true), (.requiresApproval, true), (.notFound, true),
        (.notRegistered, false), (.enabled, false),
    ]
    for (status, isEligibleLocation) in cases {
        let statusMenu = makeStatusMenu(
            service: FakeLoginItemService(status: status), isEligibleLocation: isEligibleLocation
        )
        let menu = statusMenu.menu
        #expect(!menu.autoenablesItems)
        // What AppKit runs before the menu is shown; it must change nothing.
        menu.update()
        statusMenu.menuNeedsUpdate(menu)

        #expect(statusMenu.listeningItem.isEnabled)
        #expect(statusMenu.startAtLoginItem.isEnabled == isEligibleLocation)
        #expect(!statusMenu.startAtLoginHintItem.isEnabled)

        let quit = try #require(menu.items.last)
        #expect(quit.isEnabled)
        #expect(quit.target == nil)
        #expect(quit.action == #selector(NSApplication.terminate(_:)))
    }
}

@MainActor
@Test func clickingStartAtLoginTogglesThroughTheController() {
    let service = FakeLoginItemService(status: .notRegistered)
    let statusMenu = makeStatusMenu(service: service)

    statusMenu.toggleStartAtLogin(statusMenu.startAtLoginItem)
    #expect(service.calls == ["register"])
    #expect(look(statusMenu) == onLook)

    statusMenu.toggleStartAtLogin(statusMenu.startAtLoginItem)
    #expect(service.calls == ["register", "unregister"])
    #expect(look(statusMenu) == offLook)
}

@MainActor
@Test func clickingStartAtLoginWhileApprovalIsNeededOpensSystemSettings() {
    let service = FakeLoginItemService(status: .notRegistered)
    service.statusAfterRegister = .requiresApproval
    let statusMenu = makeStatusMenu(service: service)

    statusMenu.toggleStartAtLogin(statusMenu.startAtLoginItem)
    #expect(service.calls == ["register"])
    #expect(look(statusMenu) == needsApprovalLook)

    statusMenu.toggleStartAtLogin(statusMenu.startAtLoginItem)
    #expect(service.calls == ["register", "openSystemSettings"])
    #expect(look(statusMenu) == needsApprovalLook)
}

@MainActor
@Test func aFailedRegisterLeavesTheItemOff() {
    let service = FakeLoginItemService(status: .notRegistered)
    service.registerError = NSError(domain: "SMAppServiceErrorDomain", code: 1)
    let statusMenu = makeStatusMenu(service: service)

    statusMenu.toggleStartAtLogin(statusMenu.startAtLoginItem)
    #expect(service.calls == ["register"])
    #expect(look(statusMenu) == offLook)
}

@MainActor
@Test func clickingStartAtLoginOutsideApplicationsDoesNothing() {
    let service = FakeLoginItemService(status: .notRegistered)
    let statusMenu = makeStatusMenu(service: service, isEligibleLocation: false)

    statusMenu.toggleStartAtLogin(statusMenu.startAtLoginItem)
    #expect(service.calls.isEmpty)
    #expect(look(statusMenu) == unavailableLook)
}

@MainActor
@Test func startAtLoginIsRefreshedWhenTheMenuOpens() {
    let service = FakeLoginItemService(status: .notRegistered)
    let statusMenu = makeStatusMenu(service: service)
    #expect(look(statusMenu) == offLook)

    // Changed in System Settings, behind the menu's back.
    service.status = .enabled
    #expect(look(statusMenu) == offLook)
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(look(statusMenu) == onLook)

    service.status = .requiresApproval
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(look(statusMenu) == needsApprovalLook)

    service.status = .notFound
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(look(statusMenu) == offLook)
    #expect(service.calls.isEmpty)
}

@MainActor
@Test func startAtLoginLeavesListeningAlone() {
    let tap = FakeTap()
    let service = FakeLoginItemService(status: .notRegistered)
    let statusMenu = StatusMenu(
        listening: ListeningController(tap: tap, printsStats: false),
        loginItem: makeLoginItem(service: service)
    )

    statusMenu.toggleStartAtLogin(statusMenu.startAtLoginItem)
    #expect(tap.startCalls == 0)
    #expect(statusMenu.listeningItem.title == "Start Listening")

    statusMenu.toggleListening(statusMenu.listeningItem)
    #expect(tap.isRunning)
    #expect(service.calls == ["register"])
    #expect(look(statusMenu) == onLook)
    statusMenu.toggleListening(statusMenu.listeningItem)
}
