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
    StatusMenu(playback: playback, loginItem: makeLoginItem(), versionTitle: "Version 1.2.3 (45)")
}

@MainActor
@Test func statusMenuHasPauseStartAtLoginAudioAccessAndQuit() throws {
    let statusMenu = makeStatusMenu()
    let menu = statusMenu.menu
    #expect(menu.items.count == 13)
    #expect(menu.items[0] === statusMenu.statusLineItem)

    let playback = menu.items[1]
    #expect(playback === statusMenu.playbackItem)
    #expect(playback.title == "Pause")
    #expect(playback.action == #selector(StatusMenu.togglePlayback(_:)))
    #expect(playback.target === statusMenu)

    #expect(menu.items[2].isSeparatorItem)
    #expect(menu.items[3] === statusMenu.startAtLoginItem)
    #expect(menu.items[4] === statusMenu.startAtLoginHintItem)
    #expect(menu.items[5] === statusMenu.audioAccessItem)
    #expect(menu.items[6].isSeparatorItem)
    #expect(menu.items[7] === statusMenu.tuningItem)
    #expect(menu.items[8] === statusMenu.saveStillItem)
    #expect(menu.items[9] === statusMenu.copyDiagnosticsItem)
    #expect(menu.items[10] === statusMenu.versionItem)
    #expect(menu.items[11] === statusMenu.optionSeparatorItem)
    #expect(menu.items[11].isSeparatorItem)

    let quit = try #require(menu.items.last)
    #expect(quit.title == "Quit Eye of the Universe")
    #expect(quit.action == #selector(NSApplication.terminate(_:)))
    #expect(quit.keyEquivalent == "q")
    #expect(quit.keyEquivalentModifierMask == .command)
}

@MainActor
@Test func theTuningItemOpensThePanel() {
    let statusMenu = makeStatusMenu()
    let tuning = statusMenu.tuningItem
    #expect(tuning.title == "Tuning…")
    #expect(tuning.isEnabled)
    #expect(tuning.target === statusMenu)
    #expect(tuning.action == #selector(StatusMenu.showTuning(_:)))
}

// MARK: - The Option-only items

/// The titles of the items shown, with "-" for a separator.
@MainActor
private func shownTitles(_ statusMenu: StatusMenu) -> [String] {
    statusMenu.menu.items.filter { !$0.isHidden }.map { $0.isSeparatorItem ? "-" : $0.title }
}

@MainActor
@Test func theHiddenItemsAreShownOnlyWhenTheMenuOpensWithOptionHeld() {
    let statusMenu = makeStatusMenu()
    var option = false
    statusMenu.isOptionDown = { option }
    let plain = ["Pause", "-", "Start at Login", "Audio Access…", "-", "Quit Eye of the Universe"]
    let withOption = [
        "Pause", "-", "Start at Login", "Audio Access…", "-",
        "Tuning…", "Save Still Image…", "Copy Diagnostics", "Version 1.2.3 (45)", "-",
        "Quit Eye of the Universe",
    ]

    // Before the menu has ever opened they are hidden, whatever the key.
    #expect(shownTitles(statusMenu) == plain)

    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(shownTitles(statusMenu) == plain)

    option = true
    // The key alone changes nothing; the menu has to open.
    #expect(shownTitles(statusMenu) == plain)
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(shownTitles(statusMenu) == withOption)

    option = false
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(shownTitles(statusMenu) == plain)
}

@MainActor
@Test func theVersionItemIsALineThatNeverActs() {
    let statusMenu = makeStatusMenu()
    statusMenu.isOptionDown = { true }
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    let version = statusMenu.versionItem
    #expect(version.title == "Version 1.2.3 (45)")
    #expect(!version.isEnabled)
    #expect(version.action == nil)
}

@Test func theVersionLineIsMadeFromTheShortVersionAndTheBuild() {
    #expect(StatusMenu.versionTitle(shortVersion: "0.1.0", build: "1") == "Version 0.1.0 (1)")
    #expect(StatusMenu.versionTitle(shortVersion: "0.1.0", build: nil) == "Version 0.1.0")
    #expect(StatusMenu.versionTitle(shortVersion: "0.1.0", build: "") == "Version 0.1.0")
    #expect(StatusMenu.versionTitle(shortVersion: nil, build: "1") == "Version unknown")
    #expect(StatusMenu.versionTitle(shortVersion: "", build: "1") == "Version unknown")
}

@MainActor
@Test func theSaveStillItemFollowsTuningAndSavesThroughOnSaveStill() throws {
    let statusMenu = makeStatusMenu()
    let item = statusMenu.saveStillItem
    #expect(StatusMenu.saveStillTitle == "Save Still Image…")
    #expect(item.title == "Save Still Image…")
    #expect(item.target === statusMenu)
    #expect(item.action == #selector(StatusMenu.saveStill(_:)))
    #expect(item.keyEquivalent == "")
    // Directly after Tuning and before Copy Diagnostics.
    let index = try #require(statusMenu.menu.items.firstIndex { $0 === item })
    #expect(statusMenu.menu.items[index - 1] === statusMenu.tuningItem)
    #expect(statusMenu.menu.items[index + 1] === statusMenu.copyDiagnosticsItem)

    // Option-only, like Tuning.
    var option = false
    statusMenu.isOptionDown = { option }
    #expect(item.isHidden)
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(item.isHidden)
    option = true
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(!item.isHidden)
    option = false
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(item.isHidden)

    var calls = 0
    statusMenu.onSaveStill = { calls += 1 }
    let target = try #require(item.target as? NSObject)
    let action = try #require(item.action)
    _ = target.perform(action, with: item)
    #expect(calls == 1)
}

@MainActor
@Test func theSaveStillItemIsEnabledAsCanSaveStillSaysEachTimeTheMenuOpens() {
    let statusMenu = makeStatusMenu()
    let item = statusMenu.saveStillItem
    // Disabled until the app says otherwise.
    #expect(!item.isEnabled)
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(!item.isEnabled)

    var canSave = true
    statusMenu.canSaveStill = { canSave }
    // The answer changes nothing until the menu opens.
    #expect(!item.isEnabled)
    statusMenu.isOptionDown = { true }
    statusMenu.menu.update()
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(item.isEnabled)

    canSave = false
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(!item.isEnabled)

    canSave = true
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(item.isEnabled)
}

@MainActor
@Test func theCopyDiagnosticsItemFollowsSaveStillAndCopiesThroughOnCopyDiagnostics() throws {
    let statusMenu = makeStatusMenu()
    let item = statusMenu.copyDiagnosticsItem
    #expect(StatusMenu.copyDiagnosticsTitle == "Copy Diagnostics")
    #expect(item.title == "Copy Diagnostics")
    #expect(item.target === statusMenu)
    #expect(item.action == #selector(StatusMenu.copyDiagnostics(_:)))
    #expect(item.keyEquivalent == "")
    // Directly after Save Still Image and before the version.
    let index = try #require(statusMenu.menu.items.firstIndex { $0 === item })
    #expect(statusMenu.menu.items[index - 1] === statusMenu.saveStillItem)
    #expect(statusMenu.menu.items[index + 1] === statusMenu.versionItem)

    // Option-only, like its neighbours, and enabled whether or not a still can be saved.
    var option = false
    var canSave = false
    statusMenu.isOptionDown = { option }
    statusMenu.canSaveStill = { canSave }
    #expect(item.isHidden)
    #expect(item.isEnabled)
    for (optionHeld, saveable) in [(false, false), (true, false), (true, true), (false, true), (true, false)] {
        option = optionHeld
        canSave = saveable
        statusMenu.menu.update()
        statusMenu.menuNeedsUpdate(statusMenu.menu)
        #expect(item.isHidden == !optionHeld)
        #expect(item.isEnabled)
    }
    statusMenu.togglePlayback(statusMenu.playbackItem)
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(item.isEnabled)

    // Through the item's target and action, as a click does.
    var calls = 0
    statusMenu.onCopyDiagnostics = { calls += 1 }
    let target = try #require(item.target as? NSObject)
    let action = try #require(item.action)
    _ = target.perform(action, with: item)
    #expect(calls == 1)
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

// MARK: - The status line and the icon

@MainActor
@Test func theStatusLineSaysWhyTheAppPausedItself() {
    #expect(StatusMenu.pausedOnBatteryTitle == "Paused: on battery power")
    #expect(StatusMenu.pausedByLowPowerModeTitle == "Paused: Low Power Mode")

    let onBattery = PowerConditions(onBattery: true)
    let lowPowerMode = PowerConditions(lowPowerMode: true)
    let both = PowerConditions(onBattery: true, lowPowerMode: true)
    #expect(StatusMenu.cannotHearAudioTitle == "Can't hear audio: check Audio Access")
    for deaf in [false, true] {
        func line(_ state: PlaybackState, _ power: PowerConditions) -> String? {
            StatusMenu.statusLine(state: state, power: power, cannotHearAudio: deaf)
        }
        #expect(line(.pausedByPower, onBattery) == "Paused: on battery power")
        #expect(line(.pausedByPower, lowPowerMode) == "Paused: Low Power Mode")
        // With both in force, battery is the one named.
        #expect(line(.pausedByPower, both) == "Paused: on battery power")

        for power in [PowerConditions(), onBattery, lowPowerMode, both] {
            // Paused by the user there is no line, whatever the power.
            #expect(line(.pausedByUser, power) == nil)
            // Running, the only line is the warning.
            #expect(line(.running, power) == (deaf ? "Can't hear audio: check Audio Access" : nil))
        }
    }
}

@MainActor
@Test func theWarningLineFollowsTheConditionEachTimeTheMenuOpens() {
    let playback = makePlayback()
    let statusMenu = makeStatusMenu(playback: playback)
    var deaf = false
    statusMenu.cannotHearAudio = { deaf }
    let line = statusMenu.statusLineItem

    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(line.isHidden)

    deaf = true
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(!line.isHidden)
    #expect(line.title == "Can't hear audio: check Audio Access")
    #expect(!line.isEnabled)
    // The warning does not dim the icon or change the playback item.
    #expect(!statusMenu.isIconDimmed)
    #expect(statusMenu.playbackItem.title == "Pause")

    // A pause takes the line away even if the condition were still reported.
    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(line.isHidden)
    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(!line.isHidden)

    // Paused by power, the power line wins.
    playback.powerChanged(PowerConditions(onBattery: true))
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(line.title == "Paused: on battery power")

    playback.powerChanged(PowerConditions())
    deaf = false
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(line.isHidden)
}

@MainActor
@Test func theAudioAccessItemIsAlwaysThereAndCallsOnOpenAudioAccess() throws {
    #expect(StatusMenu.audioAccessTitle == "Audio Access…")
    #expect(
        StatusMenu.audioAccessURL.absoluteString
            == "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )

    let playback = makePlayback()
    let statusMenu = makeStatusMenu(playback: playback)
    var calls = 0
    statusMenu.onOpenAudioAccess = { calls += 1 }
    let item = statusMenu.audioAccessItem
    #expect(item.title == "Audio Access…")
    #expect(item.target === statusMenu)

    // Shown and enabled in every state, with or without the warning.
    for deaf in [false, true] {
        statusMenu.cannotHearAudio = { deaf }
        for change in [{}, { statusMenu.togglePlayback(nil) }, { statusMenu.togglePlayback(nil) }] {
            change()
            statusMenu.menuNeedsUpdate(statusMenu.menu)
            #expect(!item.isHidden)
            #expect(item.isEnabled)
        }
    }

    // Through the item's target and action, as a click does.
    let target = try #require(item.target as? NSObject)
    let action = try #require(item.action)
    _ = target.perform(action, with: item)
    #expect(calls == 1)
}

@MainActor
@Test func theStatusLineIsShownOnlyWhilePausedByPower() {
    let playback = makePlayback()
    let statusMenu = makeStatusMenu(playback: playback)
    let line = statusMenu.statusLineItem
    #expect(line.isHidden)
    #expect(line.action == nil)

    // Unplugged without the menu: the line is there when the menu next opens.
    playback.powerChanged(PowerConditions(onBattery: true))
    statusMenu.menuNeedsUpdate(statusMenu.menu)
    #expect(!line.isHidden)
    #expect(line.title == "Paused: on battery power")
    #expect(!line.isEnabled)

    // Resumed by hand on battery: running, so no line.
    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(line.isHidden)

    // Paused by hand: no line either; the item reads Resume.
    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(playback.state == .pausedByUser)
    #expect(line.isHidden)
    #expect(statusMenu.playbackItem.title == "Resume")
}

@MainActor
@Test func theStatusLineNamesLowPowerModeAtLaunch() {
    let statusMenu = makeStatusMenu(playback: makePlayback(power: PowerConditions(lowPowerMode: true)))
    #expect(!statusMenu.statusLineItem.isHidden)
    #expect(statusMenu.statusLineItem.title == "Paused: Low Power Mode")
}

@MainActor
@Test func theIconIsDimmedWhilePaused() {
    let playback = makePlayback()
    let statusMenu = makeStatusMenu(playback: playback)
    #expect(!statusMenu.isIconDimmed)

    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(statusMenu.isIconDimmed)
    statusMenu.togglePlayback(statusMenu.playbackItem)
    #expect(!statusMenu.isIconDimmed)

    playback.powerChanged(PowerConditions(onBattery: true))
    #expect(statusMenu.isIconDimmed)
    playback.powerChanged(PowerConditions())
    #expect(!statusMenu.isIconDimmed)

    #expect(makeStatusMenu(playback: makePlayback(power: PowerConditions(onBattery: true))).isIconDimmed)
}

@MainActor
@Test func aChangeOfStateWithoutTheMenuUpdatesTheItems() {
    let playback = makePlayback()
    let statusMenu = makeStatusMenu(playback: playback)
    // As the app wires it.
    playback.onStateChanged = { [weak statusMenu] _ in statusMenu?.playbackStateChanged() }

    playback.powerChanged(PowerConditions(lowPowerMode: true))
    #expect(statusMenu.playbackItem.title == "Resume")
    #expect(!statusMenu.statusLineItem.isHidden)
    #expect(statusMenu.statusLineItem.title == "Paused: Low Power Mode")

    playback.powerChanged(PowerConditions())
    #expect(statusMenu.playbackItem.title == "Pause")
    #expect(statusMenu.statusLineItem.isHidden)
}

// MARK: - The glyph

@MainActor
@Test func theGlyphIsATemplateImageOfMenuBarSize() {
    let image = MenuBarGlyph.image()
    #expect(image.isTemplate)
    #expect(image.size == CGSize(width: 18, height: 18))
}

@Test func theGlyphFitsItsRectangleAndKeepsItsHoleOpen() throws {
    #expect(MenuBarGlyph.spikes.count == 10)
    let rect = CGRect(x: 0, y: 0, width: 18, height: 18)
    let path = MenuBarGlyph.path(in: rect)
    let bounds = path.boundingBoxOfPath
    #expect(rect.insetBy(dx: -0.001, dy: -0.001).contains(bounds))
    // It is fitted to the rectangle and centred in it: one side is filled.
    #expect(abs(bounds.width - 18) < 0.001 || abs(bounds.height - 18) < 0.001)
    #expect(abs(bounds.midX - 9) < 0.001)
    #expect(abs(bounds.midY - 9) < 0.001)

    let (centre, scale) = MenuBarGlyph.layout(in: rect)
    func isInk(_ x: CGFloat, _ y: CGFloat) -> Bool {
        path.contains(CGPoint(x: centre.x + x * scale, y: centre.y + y * scale), using: .winding)
    }
    // The hole is open and the ring around it is ink, in every direction.
    let ring = (MenuBarGlyph.holeRadius + MenuBarGlyph.coreRadius) / 2
    #expect(!isInk(0, 0))
    for step in 0 ..< 36 {
        let radians = CGFloat(step) * .pi / 18
        #expect(!isInk(cos(radians) * MenuBarGlyph.holeRadius * 0.9, sin(radians) * MenuBarGlyph.holeRadius * 0.9))
        #expect(isInk(cos(radians) * ring, sin(radians) * ring))
    }
    // Each spike is ink most of the way to its tip, and not beyond it.
    for tip in MenuBarGlyph.tips {
        #expect(isInk(tip.x * 0.9, tip.y * 0.9))
        #expect(!isInk(tip.x * 1.05, tip.y * 1.05))
    }
    // The longest spike is the emblem's, up and to the right.
    let longest = try #require(MenuBarGlyph.spikes.max { $0.length < $1.length })
    #expect(longest.angle > 0 && longest.angle < 90)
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
/// disable an item: the playback item and Quit stay enabled in every state. The status line and
/// the hint are never enabled.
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
        #expect(statusMenu.audioAccessItem.isEnabled)
        #expect(!statusMenu.statusLineItem.isEnabled)
        #expect(statusMenu.tuningItem.isEnabled)
        #expect(!statusMenu.versionItem.isEnabled)
        // Save Still Image follows `canSaveStill`, false unless the app sets it.
        #expect(!statusMenu.saveStillItem.isEnabled)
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
