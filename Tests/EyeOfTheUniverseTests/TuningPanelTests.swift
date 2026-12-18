import AppKit
@testable import EyeOfTheUniverse
import EyeCore
import Foundation
import Testing

// Every panel here is built on a store whose two files are in a fresh temporary folder, never in
// Application Support, with a scheduler that only keeps the delayed work. The panel is never shown,
// its meter timer is never scheduled, nothing is put on the pasteboard and no alert is run: copying
// and confirming a save as the default or a reset go through closures that record their calls.

/// Keeps scheduled work without running it.
@MainActor
private final class KeepingScheduler {
    private(set) var work: [(delay: Double, block: @MainActor () -> Void)] = []

    func schedule(_ delay: Double, _ block: @escaping @MainActor () -> Void) {
        work.append((delay, block))
    }
}

/// A panel on a store, a test-signal switch over fake taps, and readers and closures that record
/// their calls.
@MainActor
private final class PanelHarness {
    let folder: URL
    let fileURL: URL
    let defaultFileURL: URL
    let scheduler = KeepingScheduler()
    let realTap = FakeTap()
    let testTap = FakeTap()
    var meters = AudioFeatures.silent
    var performance = PerformanceReading()
    var meterReads = 0
    var performanceReads = 0
    var confirms = 0
    var resetChoice = TuningPanelController.ResetChoice.cancel
    /// What each request to confirm a reset was given: whether a default is saved.
    var resetAskedWithSavedDefault: [Bool] = []
    var saveConfirms = 0
    var saveAnswer = false
    var copies: [String] = []
    private(set) var store: TuningStore!
    private(set) var listening: ListeningController!
    private(set) var testSignal: TestSignalSwitch!
    private(set) var panel: TuningPanelController!

    /// `fileText` and `defaultText`, if given, are written to the store's tuning file and default
    /// file before the store is made. `startsOn`: the switch starts with the test signal on.
    init(
        fileText: String? = nil,
        defaultText: String? = nil,
        startsOn: Bool = false,
        schedulesMeterTimer: Bool = false
    ) throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "TuningPanelTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        fileURL = folder.appending(path: "tuning.json", directoryHint: .notDirectory)
        defaultFileURL = folder.appending(path: "default-tuning.json", directoryHint: .notDirectory)
        for (text, url) in [(fileText, fileURL), (defaultText, defaultFileURL)] {
            if let text {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url)
            }
        }
        store = TuningStore(
            fileURL: fileURL,
            defaultFileURL: defaultFileURL,
            schedule: { [unowned self] in self.scheduler.schedule($0, $1) },
            apply: { _ in },
            applyAnalysis: { _ in }
        )
        listening = ListeningController(
            tap: startsOn ? testTap : realTap,
            printsStats: false,
            schedule: { _, _ in }
        )
        testSignal = TestSignalSwitch(
            listening: listening,
            isOn: startsOn,
            currentTap: startsOn ? testTap : realTap,
            makeRealTap: { [unowned self] in self.realTap },
            makeTestTap: { [unowned self] in self.testTap }
        )
        panel = TuningPanelController(
            store: store,
            testSignal: testSignal,
            readMeters: { [unowned self] in
                self.meterReads += 1
                return self.meters
            },
            readPerformance: { [unowned self] in
                self.performanceReads += 1
                return self.performance
            },
            confirmSaveAsDefault: { [unowned self] in
                self.saveConfirms += 1
                return self.saveAnswer
            },
            confirmReset: { [unowned self] in
                self.confirms += 1
                self.resetAskedWithSavedDefault.append($0)
                return self.resetChoice
            },
            copy: { [unowned self] in self.copies.append($0) },
            schedulesMeterTimer: schedulesMeterTimer
        )
    }

    var defaultFileExists: Bool { FileManager.default.fileExists(atPath: defaultFileURL.path(percentEncoded: false)) }

    /// The keys of the rows whose names are bold, checked against both `isMarkedChanged` and the
    /// font.
    func boldKeys() -> [String] {
        let marked = panel.rows.filter(\.isMarkedChanged).map(\.parameter.key)
        let bold = panel.rows
            .filter { $0.nameLabel.font?.fontDescriptor.symbolicTraits.contains(.bold) == true }
            .map(\.parameter.key)
        #expect(marked == bold)
        return marked
    }

    func row(_ key: String) throws -> TuningRow {
        try #require(panel.rows.first { $0.parameter.key == key })
    }

    func cleanUp() {
        listening.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Sends `control`'s action to its target, as a click or a commit does.
@MainActor
private func sendAction(of control: NSControl) throws {
    let target = try #require(control.target as? NSObject)
    let action = try #require(control.action)
    _ = target.perform(action, with: control)
}

/// Types `text` into the row's field and commits it.
@MainActor
private func type(_ text: String, into row: TuningRow) throws {
    row.valueField.stringValue = text
    try sendAction(of: row.valueField)
}

private func parameter(_ key: String) throws -> TuningParameter {
    try #require(Tuning.parameters.first { $0.key == key })
}

// MARK: - Rows and headers

@MainActor
@Test func thePanelHasARowForEveryParameterInOrder() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let rows = harness.panel.rows
    #expect(rows.count == Tuning.parameters.count)
    #expect(rows.count == 108)
    for (row, parameter) in zip(rows, Tuning.parameters) {
        #expect(row.parameter.key == parameter.key)
        #expect(row.slider.minValue == parameter.range.lowerBound)
        #expect(row.slider.maxValue == parameter.range.upperBound)
        let value = harness.store.tuning[parameter]
        #expect(abs(row.slider.doubleValue - value) <= 1e-12)
        #expect(row.slider.isContinuous)
        #expect(row.nameLabel.stringValue == parameter.label)
        #expect(row.unitLabel.stringValue == parameter.unit)
        #expect(row.valueField.stringValue == TuningRow.text(for: value, in: parameter.range))
        #expect(row.valueField.isEditable)
        #expect(row.valueField.alignment == .right)
    }
}

@MainActor
@Test func thePanelHasAHeaderForEveryGroupInOrder() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    #expect(harness.panel.groupHeaders.map(\.stringValue) == TuningGroup.allCases.map(\.title))
}

@MainActor
@Test func thePanelIsBuiltAsDescribedAndNotShown() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let panel = harness.panel.panel
    #expect(panel.title == "Tuning")
    #expect(panel.styleMask.contains([.titled, .closable, .resizable, .utilityWindow]))
    #expect(panel.isFloatingPanel)
    #expect(!panel.hidesOnDeactivate)
    #expect(!panel.isReleasedWhenClosed)
    #expect(panel.delegate === harness.panel)
    #expect(!panel.isVisible)
    #expect(!harness.panel.isMeterTimerRunning)
}

@MainActor
@Test func aLoadedTuningIsShownAndOnlyItsChangesAreMarked() throws {
    let harness = try PanelHarness(fileText: #"{"eyeScale": 1.2, "flowGain": 1.5}"#)
    defer { harness.cleanUp() }
    let eyeScale = try harness.row("eyeScale")
    let flowGain = try harness.row("flowGain")
    #expect(eyeScale.slider.doubleValue == 1.2)
    #expect(eyeScale.valueField.stringValue == TuningRow.text(for: 1.2, in: eyeScale.parameter.range))
    #expect(flowGain.slider.doubleValue == 1.5)
    #expect(flowGain.valueField.stringValue == TuningRow.text(for: 1.5, in: flowGain.parameter.range))
    let marked = harness.panel.rows.filter(\.isMarkedChanged).map(\.parameter.key)
    #expect(marked == ["eyeScale", "flowGain"])
    #expect(eyeScale.nameLabel.font?.fontDescriptor.symbolicTraits.contains(.bold) == true)
    #expect(try harness.row("eyeRed").nameLabel.font?.fontDescriptor.symbolicTraits.contains(.bold) == false)
}

// MARK: - Changing values

@MainActor
@Test func movingASliderSetsTheValue() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let row = try harness.row("eyeScale")
    row.slider.doubleValue = 1.1
    try sendAction(of: row.slider)

    #expect(harness.store.tuning.eyeScale == 1.1)
    // The range, 0.3 to 1.2, spans 0.9, so the value is shown with four decimals.
    #expect(row.valueField.stringValue == "1.1000")
    #expect(row.isMarkedChanged)
    #expect(harness.panel.rows.filter(\.isMarkedChanged).map(\.parameter.key) == ["eyeScale"])
}

@MainActor
@Test func typingIntoAFieldSetsTheValue() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let row = try harness.row("eyeScale")
    let range = row.parameter.range

    try type("1.2", into: row)
    #expect(harness.store.tuning.eyeScale == 1.2)
    #expect(row.valueField.stringValue == TuningRow.text(for: 1.2, in: range))

    try type("  0.95 ", into: row)
    #expect(harness.store.tuning.eyeScale == 0.95)
    #expect(row.valueField.stringValue == TuningRow.text(for: 0.95, in: range))
    #expect(row.slider.doubleValue == 0.95)

    try type("abc", into: row)
    #expect(harness.store.tuning.eyeScale == 0.95)
    #expect(row.valueField.stringValue == TuningRow.text(for: 0.95, in: range))

    try type("5", into: row)
    #expect(harness.store.tuning.eyeScale == range.upperBound)
    #expect(row.valueField.stringValue == TuningRow.text(for: range.upperBound, in: range))
    #expect(row.slider.doubleValue == range.upperBound)
}

@MainActor
@Test func resetGoesBackToTheDefaultsOnlyWhenConfirmed() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let eyeScale = try parameter("eyeScale")
    let flowGain = try parameter("flowGain")
    harness.store.set(eyeScale, to: 1.2)
    harness.store.set(flowGain, to: 1.5)
    let changed = harness.store.tuning

    harness.resetChoice = .cancel
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.confirms == 1)
    #expect(harness.store.tuning == changed)
    #expect(harness.panel.rows.filter(\.isMarkedChanged).count == 2)

    harness.resetChoice = .toDefault
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.confirms == 2)
    #expect(harness.store.tuning == .defaults)
    for row in harness.panel.rows {
        let value = row.parameter.defaultValue
        #expect(abs(row.slider.doubleValue - value) <= 1e-12)
        #expect(row.valueField.stringValue == TuningRow.text(for: value, in: row.parameter.range))
        #expect(!row.isMarkedChanged)
    }
}

@MainActor
@Test func copyAsJSONHandsOverTheWholeTuning() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    harness.store.set(try parameter("eyeScale"), to: 1.1)
    try sendAction(of: harness.panel.copyButton)
    #expect(harness.copies == [harness.store.tuning.jsonText()])
}

@MainActor
@Test func theTestSignalCheckboxDrivesTheSwitch() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let checkbox = harness.panel.testSignalCheckbox
    #expect(checkbox.state == .off)

    checkbox.state = .on
    try sendAction(of: checkbox)
    #expect(harness.testSignal.isOn)
    #expect(harness.listening.tap === harness.testTap)
    #expect(checkbox.state == .on)

    checkbox.state = .off
    try sendAction(of: checkbox)
    #expect(!harness.testSignal.isOn)
    #expect(checkbox.state == .off)

    let startsOn = try PanelHarness(startsOn: true)
    defer { startsOn.cleanUp() }
    #expect(startsOn.panel.testSignalCheckbox.state == .on)
}

// MARK: - Meters

@MainActor
@Test func theMetersShowTheReading() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let bars = harness.panel.meterBars
    #expect(bars.count == 8)
    #expect(TuningPanelController.meterTitles == ["Level", "Bass", "Mid", "High", "Drama", "Beat", "Singing", "Voice"])

    harness.meters = AudioFeatures(
        level: 0.5, bass: 0.25, mid: 0.75, high: 0.1, beat: 0.8, drama: 0.6, isSilent: false, voice: 0.3, singing: 0.9
    )
    harness.panel.refreshMeters()
    #expect(harness.meterReads == 1)
    #expect(harness.performanceReads == 1)
    for (bar, expected) in zip(bars, [0.5, 0.25, 0.75, 0.1, 0.6, 0.8, 0.9, 0.3]) {
        #expect(abs(bar.doubleValue - expected) <= 1e-6)
    }
    #expect(harness.panel.silenceLabel.stringValue == "")

    harness.meters = .silent
    harness.panel.refreshMeters()
    #expect(harness.meterReads == 2)
    #expect(harness.performanceReads == 2)
    for bar in bars.prefix(5) + bars.suffix(2) {
        #expect(abs(bar.doubleValue) <= 1e-6)
    }
    #expect(harness.panel.silenceLabel.stringValue == "Silent")
    #expect(abs(bars[5].doubleValue - 0.8 * 0.7) <= 1e-6)
}

@MainActor
@Test func theMetersShowThePerformance() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    harness.performance = PerformanceReading(framesPerSecond: 59.96, cpuTime: 0.00042, gpuTime: 0.0011)
    harness.panel.refreshMeters()
    #expect(harness.panel.performanceLabel.stringValue == "60.0 frames/s · CPU 0.42 ms · GPU 1.10 ms")
}

@Test func theBeatLampHoldsAndFades() {
    #expect(TuningPanelController.beatLamp(previous: 0, strongest: 0.5) == 0.5)
    #expect(abs(TuningPanelController.beatLamp(previous: 0.5, strongest: 0) - 0.35) <= 1e-12)
    #expect(TuningPanelController.beatLamp(previous: 0.5, strongest: 0.9) == 0.9)
    #expect(TuningPanelController.beatLamp(previous: 0.012, strongest: 0) == 0)
    // Without a beat it only ever falls, and reaches 0.
    var lamp = 1.0
    for _ in 0 ..< 20 {
        let next = TuningPanelController.beatLamp(previous: lamp, strongest: 0)
        #expect(next <= lamp)
        lamp = next
    }
    #expect(lamp == 0)
}

@Test func performanceTextReadsAsDescribed() {
    #expect(
        TuningPanelController.performanceText(
            PerformanceReading(framesPerSecond: 59.96, cpuTime: 0.00042, gpuTime: 0.0011)
        ) == "60.0 frames/s · CPU 0.42 ms · GPU 1.10 ms"
    )
    #expect(TuningPanelController.performanceText(PerformanceReading()) == "n/a frames/s · CPU n/a · GPU n/a")
}

@Test func valuesAreShownWithDecimalsByTheirRange() {
    #expect(TuningRow.decimals(for: 0 ... 12000) == 1)
    #expect(TuningRow.decimals(for: 0 ... 40) == 2)
    #expect(TuningRow.decimals(for: 0 ... 3) == 3)
    #expect(TuningRow.decimals(for: 0 ... 0.5) == 4)
    #expect(TuningRow.decimals(for: 0 ... 0.03) == 5)
    #expect(TuningRow.text(for: 0.0015, in: 0 ... 0.01) == "0.00150")
    #expect(TuningRow.text(for: 12000, in: 20 ... 20000) == "12000.0")
}

// MARK: - The store

@MainActor
@Test func aChangeMadeOutsideThePanelIsShown() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let row = try harness.row("eyeScale")
    harness.store.set(row.parameter, to: 0.5)
    #expect(row.slider.doubleValue == 0.5)
    #expect(row.valueField.stringValue == TuningRow.text(for: 0.5, in: row.parameter.range))
    #expect(row.isMarkedChanged)
}

// MARK: - Sound to screen

@Test func delayTextReadsAsDescribed() {
    #expect(
        TuningPanelController.delayText(PerformanceReading(delay: 0.0481, beatDelay: 0.0587, worstBeatDelay: 0.0716))
            == "Sound to screen 48 ms · beats 59 ms · worst 72 ms"
    )
    #expect(TuningPanelController.delayText(PerformanceReading()) == "Sound to screen n/a")
    #expect(
        TuningPanelController.delayText(PerformanceReading(delay: 0.0481, beatDelay: 0.0587))
            == "Sound to screen 48 ms · beats 59 ms · worst n/a"
    )
}

@MainActor
@Test func theMetersShowTheDelays() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    harness.performance = PerformanceReading(
        framesPerSecond: 59.96, cpuTime: 0.00042, gpuTime: 0.0011,
        delay: 0.0481, beatDelay: 0.0587, worstBeatDelay: 0.0716
    )
    harness.panel.refreshMeters()
    #expect(harness.performanceReads == 1)
    #expect(harness.panel.delayLabel.stringValue == "Sound to screen 48 ms · beats 59 ms · worst 72 ms")
    #expect(harness.panel.performanceLabel.stringValue == "60.0 frames/s · CPU 0.42 ms · GPU 1.10 ms")
}

// MARK: - Save as Default

@MainActor
@Test func saveAsDefaultSitsBetweenCopyAndReset() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let panel: TuningPanelController = harness.panel
    #expect(panel.saveDefaultButton.title == "Save as Default…")
    #expect(panel.copyButton.title == "Copy as JSON")
    #expect(panel.resetButton.title == "Reset…")
    let controls = try #require(panel.saveDefaultButton.superview as? NSStackView)
    let order = controls.arrangedSubviews
    let copy = try #require(order.firstIndex { $0 === panel.copyButton })
    let save = try #require(order.firstIndex { $0 === panel.saveDefaultButton })
    let reset = try #require(order.firstIndex { $0 === panel.resetButton })
    #expect(copy + 1 == save)
    #expect(save + 1 == reset)
}

@MainActor
@Test func saveAsDefaultIsEnabledOnlyWhileTheTuningDiffersFromTheDefault() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let button = harness.panel.saveDefaultButton
    let row = try harness.row("eyeScale")
    #expect(!button.isEnabled)

    row.slider.doubleValue = 1.1
    try sendAction(of: row.slider)
    #expect(button.isEnabled)

    row.slider.doubleValue = row.parameter.defaultValue
    try sendAction(of: row.slider)
    #expect(!button.isEnabled)

    row.slider.doubleValue = 1.1
    try sendAction(of: row.slider)
    harness.saveAnswer = true
    try sendAction(of: button)
    #expect(harness.saveConfirms == 1)
    #expect(harness.store.defaultTuning.eyeScale == 1.1)
    #expect(harness.defaultFileExists)
    #expect(!button.isEnabled)

    harness.store.set(row.parameter, to: 0.5)
    #expect(button.isEnabled)

    harness.resetChoice = .toDefault
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.store.tuning.eyeScale == 1.1)
    #expect(!button.isEnabled)

    harness.resetChoice = .toBaked
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.store.tuning == .defaults)
    #expect(button.isEnabled)
}

@MainActor
@Test func saveAsDefaultSavesNothingUnlessConfirmed() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    harness.store.set(try parameter("eyeScale"), to: 1.1)
    let tuning = harness.store.tuning

    harness.saveAnswer = false
    try sendAction(of: harness.panel.saveDefaultButton)
    #expect(harness.saveConfirms == 1)
    #expect(harness.store.defaultTuning == .defaults)
    #expect(harness.store.tuning == tuning)
    #expect(!harness.defaultFileExists)
    #expect(harness.panel.saveDefaultButton.isEnabled)
    #expect(harness.boldKeys() == ["eyeScale"])
}

@MainActor
@Test func resetOffersTheBakedValuesOnlyWithASavedDefault() throws {
    let harness = try PanelHarness(defaultText: #"{"eyeScale": 1.2}"#)
    defer { harness.cleanUp() }
    let saved = harness.store.defaultTuning
    #expect(saved.eyeScale == 1.2)
    harness.store.set(try parameter("flowGain"), to: 1.5)
    let changed = harness.store.tuning

    harness.resetChoice = .cancel
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.store.tuning == changed)

    harness.resetChoice = .toDefault
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.store.tuning == saved)

    harness.store.set(try parameter("flowGain"), to: 1.5)
    harness.resetChoice = .toBaked
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.store.tuning == .defaults)
    #expect(harness.store.defaultTuning == saved)
    #expect(harness.confirms == 3)
    #expect(harness.resetAskedWithSavedDefault == [true, true, true])

    let unsaved = try PanelHarness()
    defer { unsaved.cleanUp() }
    unsaved.store.set(try parameter("flowGain"), to: 1.5)
    unsaved.resetChoice = .toDefault
    try sendAction(of: unsaved.panel.resetButton)
    #expect(unsaved.store.tuning == .defaults)
    #expect(unsaved.resetAskedWithSavedDefault == [false])
}

@MainActor
@Test func namesAreBoldWhereTheyDifferFromTheSavedDefault() throws {
    let harness = try PanelHarness(defaultText: #"{"eyeScale": 1.2}"#)
    defer { harness.cleanUp() }
    #expect(try harness.row("eyeScale").slider.doubleValue == 1.2)
    #expect(harness.boldKeys().isEmpty)

    harness.resetChoice = .toBaked
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.boldKeys() == ["eyeScale"])

    harness.resetChoice = .toDefault
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.boldKeys().isEmpty)

    let flowGain = try harness.row("flowGain")
    flowGain.slider.doubleValue = 1.5
    try sendAction(of: flowGain.slider)
    #expect(harness.boldKeys() == ["flowGain"])

    harness.saveAnswer = true
    try sendAction(of: harness.panel.saveDefaultButton)
    #expect(harness.boldKeys().isEmpty)

    harness.resetChoice = .toBaked
    try sendAction(of: harness.panel.resetButton)
    #expect(harness.boldKeys() == ["eyeScale", "flowGain"])
}

@MainActor
@Test func theAlertsReadAsDescribed() {
    let save = TuningPanelController.saveAsDefaultAlert()
    #expect(save.messageText == "Save the current values as the default?")
    #expect(save.informativeText == "Reset will return to these values from now on.")
    #expect(save.buttons.map(\.title) == ["Save", "Cancel"])

    let reset = TuningPanelController.resetAlert(hasSavedDefault: false)
    #expect(reset.messageText == "Reset every value to its default?")
    #expect(reset.informativeText == "This discards the tuning saved on this Mac.")
    #expect(reset.buttons.map(\.title) == ["Reset", "Cancel"])

    let resetWithDefault = TuningPanelController.resetAlert(hasSavedDefault: true)
    #expect(resetWithDefault.messageText == "Reset every value to its default?")
    #expect(
        resetWithDefault.informativeText
            == "Reset returns to the default you saved. Original Values returns to the values the app came with, "
            + "and keeps your saved default."
    )
    #expect(resetWithDefault.buttons.map(\.title) == ["Reset", "Cancel", "Original Values"])
}

// MARK: - Effect switches

/// Whether `checkbox`'s title is bold.
@MainActor
private func isBold(_ checkbox: NSButton) -> Bool {
    checkbox.font?.fontDescriptor.symbolicTraits.contains(.bold) == true
}

@MainActor
@Test func thereIsAnEnabledCheckboxUnderTheHeadingOfEveryGroupWithAnEffect() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let panel: TuningPanelController = harness.panel
    #expect(panel.effectCheckboxes.count == 11)
    #expect(panel.checkboxEffects == Effect.allCases)
    #expect(panel.effectCheckboxes.allSatisfy { $0.title == "Enabled" })
    #expect(panel.effectCheckboxes.allSatisfy { $0.state == .on })
    #expect(panel.effectCheckboxes.allSatisfy { !isBold($0) })

    // Each sits on its own line directly under its group's heading, above the group's rows.
    let stack = try #require(panel.groupHeaders[0].superview as? NSStackView)
    let views = stack.arrangedSubviews
    for (group, header) in zip(TuningGroup.allCases, panel.groupHeaders) {
        let headerIndex = try #require(views.firstIndex { $0 === header })
        let firstRow = try #require(panel.rows.first { $0.parameter.group == group })
        let firstRowIndex = try #require(views.firstIndex { $0 === firstRow })
        if let effect = group.effect {
            let checkbox = panel.effectCheckboxes[try #require(Effect.allCases.firstIndex(of: effect))]
            #expect(views[headerIndex + 1] === checkbox, "\(group)")
            #expect(firstRowIndex == headerIndex + 2, "\(group)")
        } else {
            #expect(firstRowIndex == headerIndex + 1, "\(group)")
        }
    }
}

@MainActor
@Test func clickingACheckboxSetsTheSwitch() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    let panel: TuningPanelController = harness.panel
    for (index, effect) in Effect.allCases.enumerated() {
        let checkbox = panel.effectCheckboxes[index]
        checkbox.state = .off
        try sendAction(of: checkbox)
        #expect(!harness.store.tuning[effect: effect], "\(effect)")
        #expect(checkbox.state == .off, "\(effect)")
        #expect(isBold(checkbox), "\(effect)")
        #expect(panel.saveDefaultButton.isEnabled, "\(effect)")
        // The others are untouched.
        for (other, otherCheckbox) in zip(Effect.allCases, panel.effectCheckboxes) where other != effect {
            #expect(otherCheckbox.state == .on, "\(effect), \(other)")
            #expect(!isBold(otherCheckbox), "\(effect), \(other)")
        }

        checkbox.state = .on
        try sendAction(of: checkbox)
        #expect(harness.store.tuning == .defaults, "\(effect)")
        #expect(!isBold(checkbox), "\(effect)")
        #expect(!panel.saveDefaultButton.isEnabled, "\(effect)")
    }
}

@MainActor
@Test func theCheckboxesShowTheStore() throws {
    let harness = try PanelHarness(fileText: #"{"raysOn": false}"#, defaultText: #"{"colourOn": false}"#)
    defer { harness.cleanUp() }
    let panel: TuningPanelController = harness.panel
    let rays = panel.effectCheckboxes[1]
    let colour = panel.effectCheckboxes[10]
    #expect(rays.state == .off)
    #expect(isBold(rays))
    // The tuning file is read relative to the baked values, so the colour is on, unlike the default.
    #expect(colour.state == .on)
    #expect(isBold(colour))

    // A change made outside the panel is shown.
    harness.store.set(.colour, to: false)
    #expect(colour.state == .off)
    #expect(!isBold(colour))

    harness.resetChoice = .toBaked
    try sendAction(of: panel.resetButton)
    #expect(panel.effectCheckboxes.allSatisfy { $0.state == .on })
    #expect(isBold(colour))
    #expect(!isBold(rays))

    harness.resetChoice = .toDefault
    try sendAction(of: panel.resetButton)
    #expect(colour.state == .off)
    #expect(rays.state == .on)
    #expect(panel.effectCheckboxes.allSatisfy { !isBold($0) })
}

@MainActor
@Test func rowsAreGreyedWhileASwitchTheyNeedIsOff() throws {
    let harness = try PanelHarness()
    defer { harness.cleanUp() }
    #expect(harness.panel.rows.allSatisfy { !$0.isGreyed && $0.slider.isEnabled && $0.valueField.isEnabled })

    /// Checks that `row` is greyed in every way, or in none.
    func expectGreyed(_ row: TuningRow, _ greyed: Bool) {
        let key = row.parameter.key
        #expect(row.isGreyed == greyed, "\(key)")
        #expect(row.slider.isEnabled == !greyed, "\(key)")
        #expect(row.valueField.isEnabled == !greyed, "\(key)")
        #expect(row.nameLabel.textColor == (greyed ? .disabledControlTextColor : .labelColor), "\(key)")
        #expect(row.unitLabel.textColor == (greyed ? .disabledControlTextColor : .secondaryLabelColor), "\(key)")
    }

    harness.store.set(try parameter("glowGain"), to: 2)
    harness.panel.effectCheckboxes[0].state = .off
    try sendAction(of: harness.panel.effectCheckboxes[0])
    #expect(!harness.store.tuning[effect: .glow])

    expectGreyed(try harness.row("glowGain"), true)
    expectGreyed(try harness.row("flashGain"), true)
    expectGreyed(try harness.row("haloStrength"), false)
    expectGreyed(try harness.row("glowRed"), false)
    expectGreyed(try harness.row("flowGain"), false)

    // A greyed row keeps its value and its bold name.
    let glowGain = try harness.row("glowGain")
    #expect(glowGain.slider.doubleValue == 2)
    #expect(glowGain.valueField.stringValue == TuningRow.text(for: 2, in: glowGain.parameter.range))
    #expect(glowGain.isMarkedChanged)
    #expect(glowGain.nameLabel.font?.fontDescriptor.symbolicTraits.contains(.bold) == true)

    // Every row is greyed exactly when a switch it needs is off.
    harness.store.set(.warp, to: false)
    for row in harness.panel.rows {
        let greyed = row.parameter.needs.contains(.glow) || row.parameter.needs.contains(.warp)
        expectGreyed(row, greyed)
    }

    harness.store.set(.glow, to: true)
    harness.store.set(.warp, to: true)
    for row in harness.panel.rows {
        expectGreyed(row, false)
    }
}
