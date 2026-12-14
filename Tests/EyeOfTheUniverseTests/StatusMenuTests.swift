import AppKit
import EyeCore
@testable import EyeOfTheUniverse
import Testing

/// Counts what a playback controller asks of listening; nothing else it does is looked at here.
@MainActor
private final class PlaybackRecorder {
    var starts = 0
    var stops = 0
}

/// A started playback controller on collaborators that do nothing but count listening, with a
/// frame already drawn and the scene always at rest, so a pause settles at once.
@MainActor
private func makePlayback(
    power: PowerConditions = PowerConditions(),
    recorder: PlaybackRecorder = PlaybackRecorder()
) -> PlaybackController {
    let playback = PlaybackController(
        power: power,
        collaborators: PlaybackController.Collaborators(
            setResting: { _ in },
            isSceneAtRest: { true },
            settleAtOnce: {},
            restEaseOut: { 1 },
            setViewsPaused: { _ in },
            startListening: { recorder.starts += 1 },
            stopListening: { recorder.stops += 1 },
            hasDrawnAFrame: { true }
        ),
        printsStats: false,
        schedule: { _, _ in }
    )
    playback.start()
    return playback
}

@MainActor
private func makeStatusMenu(playback: PlaybackController = makePlayback()) -> StatusMenu {
    StatusMenu(playback: playback, loginItem: makeLoginItem())
}

@MainActor
@Test func statusMenuHasPauseStartAtLoginAndQuit() throws {
    let statusMenu = makeStatusMenu()
    let menu = statusMenu.menu
    #expect(menu.items.count == 7)

    let playback = try #require(menu.items.dropFirst().first)
    #expect(playback === statusMenu.playbackItem)
    #expect(playback.title == "Pause")
    #expect(playback.action == #selector(StatusMenu.togglePlayback(_:)))
    #expect(playback.target === statusMenu)

    #expect(menu.items[2].isSeparatorItem)
    #expect(menu.items[3] === statusMenu.startAtLoginItem)
    #expect(menu.items[4] === statusMenu.startAtLoginHintItem)
    #expect(menu.items[5].isSeparatorItem)

    let quit = try #require(menu.items.last)
    #expect(quit.title == "Quit Eye of the Universe")
    #expect(quit.action == #selector(NSApplication.terminate(_:)))
    #expect(quit.keyEquivalent == "q")
    #expect(quit.keyEquivalentModifierMask == .command)
}

@MainActor
@Test func theTuningItemComesFirst() throws {
    let statusMenu = makeStatusMenu()
    let tuning = try #require(statusMenu.menu.items.first)
    #expect(tuning === statusMenu.tuningItem)
    #expect(tuning.title == "Tuning…")
    #expect(tuning.isEnabled)
    #expect(tuning.target === statusMenu)
    #expect(tuning.action == #selector(StatusMenu.showTuning(_:)))
}

@MainActor
@Test func choosingTheTuningItemCallsOnShowTuning() throws {
    let statusMenu = makeStatusMenu()
    var calls = 0
    statusMenu.onShowTuning = { calls += 1 }
    let item = statusMenu.tuningItem
    let target = try #require(item.target as? NSObject)
    let action = try #require(item.action)
    _ = target.perform(action, with: item)
    #expect(calls == 1)
}

@MainActor
@Test func thePlaybackItemPausesAndResumes() throws {
    let recorder = PlaybackRecorder()
    let playback = makePlayback(recorder: recorder)
    let statusMenu = makeStatusMenu(playback: playback)
    #expect(StatusMenu.pauseTitle == "Pause")
    #expect(StatusMenu.resumeTitle == "Resume")
    #expect(recorder.starts == 1)

    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(playback.state == .pausedByUser)
    #expect(statusMenu.playbackItem.title == "Resume")
    #expect(recorder.stops == 1)

    // Through the item's target and action, as a click does.
    let item = statusMenu.playbackItem
    let target = try #require(item.target as? NSObject)
    let action = try #require(item.action)
    _ = target.perform(action, with: item)
    #expect(playback.state == .running)
    #expect(statusMenu.playbackItem.title == "Pause")
    #expect(recorder.starts == 2)
}

@MainActor
@Test func aLaunchPausedByPowerOffersResume() {
    let playback = makePlayback(power: PowerConditions(onBattery: true))
    let statusMenu = makeStatusMenu(playback: playback)
    #expect(statusMenu.playbackItem.title == "Resume")

    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(playback.state == .running)
    #expect(statusMenu.playbackItem.title == "Pause")
}

@MainActor
@Test func thePlaybackItemIsRefreshedWhenTheMenuOpens() {
    let playback = makePlayback()
    let statusMenu = makeStatusMenu(playback: playback)
    #expect(statusMenu.menu.delegate === statusMenu)
    #expect(statusMenu.playbackItem.title == "Pause")

    // Paused by power, without the menu.
    playback.powerChanged(PowerConditions(onBattery: true))
    #expect(statusMenu.playbackItem.title == "Pause")
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(statusMenu.playbackItem.title == "Resume")

    playback.powerChanged(PowerConditions())
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(statusMenu.playbackItem.title == "Pause")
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
        playback: makePlayback(),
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
/// disable an item: the playback item and Quit stay enabled in every state.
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

        #expect(statusMenu.playbackItem.isEnabled)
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
@Test func startAtLoginLeavesPlaybackAlone() {
    let recorder = PlaybackRecorder()
    let playback = makePlayback(recorder: recorder)
    let service = FakeLoginItemService(status: .notRegistered)
    let statusMenu = StatusMenu(playback: playback, loginItem: makeLoginItem(service: service))

    statusMenu.toggleStartAtLogin(statusMenu.startAtLoginItem)
    #expect(playback.state == .running)
    #expect(recorder.starts == 1)
    #expect(recorder.stops == 0)
    #expect(statusMenu.playbackItem.title == "Pause")

    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(playback.state == .pausedByUser)
    #expect(service.calls == ["register"])
    #expect(look(statusMenu) == onLook)
}
