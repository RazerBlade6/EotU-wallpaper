import EyeCore
import Testing

@Test func conditionsStartWithNothingHidingTheWallpaper() {
    let conditions = VisibilityConditions()
    #expect(conditions.screensAwake)
    #expect(conditions.sessionActive)
    #expect(!conditions.screenLocked)
    #expect(conditions.hiddenReasons(windowVisible: true).isEmpty)
    #expect(conditions.isVisible(windowVisible: true))
}

@Test func reasonNamesAndOrder() {
    #expect(HiddenReason.allCases == [.occluded, .screensAsleep, .sessionInactive, .screenLocked])
    #expect(HiddenReason.allCases.map(\.name) == ["occluded", "screens asleep", "session inactive", "screen locked"])
}

/// One row of the rule: the window's own report, the three Mac-wide facts, and the reasons expected.
private struct Case: Sendable, CustomTestStringConvertible {
    let windowVisible: Bool
    let screensAwake: Bool
    let sessionActive: Bool
    let screenLocked: Bool
    let reasons: [HiddenReason]

    var testDescription: String {
        "window \(windowVisible), awake \(screensAwake), active \(sessionActive), locked \(screenLocked)"
    }
}

private let everyCombination: [Case] = [
    Case(windowVisible: true, screensAwake: true, sessionActive: true, screenLocked: false, reasons: []),
    Case(windowVisible: false, screensAwake: true, sessionActive: true, screenLocked: false, reasons: [.occluded]),
    Case(windowVisible: true, screensAwake: false, sessionActive: true, screenLocked: false, reasons: [.screensAsleep]),
    Case(windowVisible: false, screensAwake: false, sessionActive: true, screenLocked: false,
         reasons: [.occluded, .screensAsleep]),
    Case(windowVisible: true, screensAwake: true, sessionActive: false, screenLocked: false,
         reasons: [.sessionInactive]),
    Case(windowVisible: false, screensAwake: true, sessionActive: false, screenLocked: false,
         reasons: [.occluded, .sessionInactive]),
    Case(windowVisible: true, screensAwake: false, sessionActive: false, screenLocked: false,
         reasons: [.screensAsleep, .sessionInactive]),
    Case(windowVisible: false, screensAwake: false, sessionActive: false, screenLocked: false,
         reasons: [.occluded, .screensAsleep, .sessionInactive]),
    Case(windowVisible: true, screensAwake: true, sessionActive: true, screenLocked: true, reasons: [.screenLocked]),
    Case(windowVisible: false, screensAwake: true, sessionActive: true, screenLocked: true,
         reasons: [.occluded, .screenLocked]),
    Case(windowVisible: true, screensAwake: false, sessionActive: true, screenLocked: true,
         reasons: [.screensAsleep, .screenLocked]),
    Case(windowVisible: false, screensAwake: false, sessionActive: true, screenLocked: true,
         reasons: [.occluded, .screensAsleep, .screenLocked]),
    Case(windowVisible: true, screensAwake: true, sessionActive: false, screenLocked: true,
         reasons: [.sessionInactive, .screenLocked]),
    Case(windowVisible: false, screensAwake: true, sessionActive: false, screenLocked: true,
         reasons: [.occluded, .sessionInactive, .screenLocked]),
    Case(windowVisible: true, screensAwake: false, sessionActive: false, screenLocked: true,
         reasons: [.screensAsleep, .sessionInactive, .screenLocked]),
    Case(windowVisible: false, screensAwake: false, sessionActive: false, screenLocked: true,
         reasons: [.occluded, .screensAsleep, .sessionInactive, .screenLocked]),
]

@Test func theTableCoversAllSixteenCombinations() {
    let keys = Set(everyCombination.map { [$0.windowVisible, $0.screensAwake, $0.sessionActive, $0.screenLocked] })
    #expect(everyCombination.count == 16)
    #expect(keys.count == 16)
}

@Test(arguments: everyCombination)
private func ruleOverEveryCombination(_ row: Case) {
    let conditions = VisibilityConditions(
        screensAwake: row.screensAwake,
        sessionActive: row.sessionActive,
        screenLocked: row.screenLocked
    )
    #expect(conditions.hiddenReasons(windowVisible: row.windowVisible) == row.reasons)
    #expect(conditions.isVisible(windowVisible: row.windowVisible) == row.reasons.isEmpty)
}
