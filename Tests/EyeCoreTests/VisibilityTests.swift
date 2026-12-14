import EyeCore
import Testing

@Test func conditionsStartWithNothingHidingTheWallpaper() {
    let conditions = VisibilityConditions()
    #expect(conditions.screensAwake)
    #expect(conditions.sessionActive)
    #expect(conditions.hiddenReasons(windowVisible: true).isEmpty)
    #expect(conditions.isVisible(windowVisible: true))
}

@Test func reasonNamesAndOrder() {
    #expect(HiddenReason.allCases == [.occluded, .screensAsleep, .sessionInactive])
    #expect(HiddenReason.allCases.map(\.name) == ["occluded", "screens asleep", "session inactive"])
}

/// One row of the rule: the window's own report, the two Mac-wide facts, and the reasons expected.
private struct Case: Sendable, CustomTestStringConvertible {
    let windowVisible: Bool
    let screensAwake: Bool
    let sessionActive: Bool
    let reasons: [HiddenReason]

    var testDescription: String {
        "window \(windowVisible), awake \(screensAwake), active \(sessionActive)"
    }
}

private let everyCombination: [Case] = [
    Case(windowVisible: true, screensAwake: true, sessionActive: true, reasons: []),
    Case(windowVisible: false, screensAwake: true, sessionActive: true, reasons: [.occluded]),
    Case(windowVisible: true, screensAwake: false, sessionActive: true, reasons: [.screensAsleep]),
    Case(windowVisible: false, screensAwake: false, sessionActive: true, reasons: [.occluded, .screensAsleep]),
    Case(windowVisible: true, screensAwake: true, sessionActive: false, reasons: [.sessionInactive]),
    Case(windowVisible: false, screensAwake: true, sessionActive: false, reasons: [.occluded, .sessionInactive]),
    Case(windowVisible: true, screensAwake: false, sessionActive: false, reasons: [.screensAsleep, .sessionInactive]),
    Case(windowVisible: false, screensAwake: false, sessionActive: false,
         reasons: [.occluded, .screensAsleep, .sessionInactive]),
]

@Test func theTableCoversAllEightCombinations() {
    let keys = Set(everyCombination.map { [$0.windowVisible, $0.screensAwake, $0.sessionActive] })
    #expect(everyCombination.count == 8)
    #expect(keys.count == 8)
}

@Test(arguments: everyCombination)
private func ruleOverEveryCombination(_ row: Case) {
    let conditions = VisibilityConditions(screensAwake: row.screensAwake, sessionActive: row.sessionActive)
    #expect(conditions.hiddenReasons(windowVisible: row.windowVisible) == row.reasons)
    #expect(conditions.isVisible(windowVisible: row.windowVisible) == row.reasons.isEmpty)
}
