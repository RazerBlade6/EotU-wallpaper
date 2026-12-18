import AppKit
import EyeCore

/// The tuning panel: meters for the audio and the frame times, the test-signal switch, Copy as JSON,
/// Save as Default and Reset, and a slider for every value of the tuning, in its groups, with the
/// switch of the group's effect, where it has one, under its heading.
///
/// The panel is built at once but shown only by `show()`. The meters are read by a timer that runs
/// only while the panel is shown.
@MainActor
final class TuningPanelController: NSObject, NSWindowDelegate {
    /// How often the meters are read while the panel is shown, in seconds.
    static let meterInterval = 0.1
    /// The panel's content size, in points.
    static let contentSize = NSSize(width: 440, height: 680)
    static let minimumContentSize = NSSize(width: 380, height: 320)
    /// The titles of the meters, in the order of `meterBars`.
    static let meterTitles = ["Level", "Bass", "Mid", "High", "Drama", "Beat", "Singing", "Voice"]

    /// What was chosen when asked whether to reset.
    enum ResetChoice {
        /// Nothing is reset.
        case cancel
        /// Back to the default, through the store's `reset()`.
        case toDefault
        /// Back to the baked values, through the store's `resetToBaked()`.
        case toBaked
    }

    let panel: NSPanel
    /// Level, Bass, Mid, High, Drama, Beat, Singing and Voice, each from 0 to 1.
    let meterBars: [NSLevelIndicator]
    /// "Silent" while the analysis reads silence, otherwise empty.
    let silenceLabel: NSTextField
    /// The frame rate and the frame times, from `performanceText(_:)`.
    let performanceLabel: NSTextField
    /// The delays from the sound to the screen, from `delayText(_:)`.
    let delayLabel: NSTextField
    let testSignalCheckbox: NSButton
    let copyButton: NSButton
    /// Enabled only while the tuning differs from the default.
    let saveDefaultButton: NSButton
    let resetButton: NSButton
    /// One for each `TuningGroup`, in order.
    let groupHeaders: [NSTextField]
    /// The "Enabled" checkbox of each group that has an effect, in the order of the groups, which is
    /// that of `Effect.allCases`. Each sits on its own line under its group's heading, and its title
    /// is bold while the switch differs from the default's.
    let effectCheckboxes: [NSButton]
    /// The effect of each of `effectCheckboxes`, in its order.
    let checkboxEffects: [Effect]
    /// One for each of `Tuning.parameters`, in its order.
    let rows: [TuningRow]

    private let store: TuningStore
    private let testSignal: TestSignalSwitch
    private let readMeters: @MainActor () -> AudioFeatures
    private let readPerformance: @MainActor () -> PerformanceReading
    private let confirmSaveAsDefault: @MainActor () -> Bool
    /// Asks whether to reset, given whether the default is one the user saved, that is, whether it
    /// differs from the baked values.
    private let confirmReset: @MainActor (Bool) -> ResetChoice
    private let copy: @MainActor (String) -> Void
    private let schedulesMeterTimer: Bool
    private var meterTimer: Timer?
    /// What the beat lamp showed last.
    private var beatLamp = 0.0

    /// Whether the meters are being read, which they are while the panel is shown.
    var isMeterTimerRunning: Bool { meterTimer != nil }

    /// Builds the panel without showing it. `schedulesMeterTimer` false keeps `show()` from starting
    /// the meter timer, for tests.
    init(
        store: TuningStore,
        testSignal: TestSignalSwitch,
        readMeters: @escaping @MainActor () -> AudioFeatures,
        readPerformance: @escaping @MainActor () -> PerformanceReading,
        confirmSaveAsDefault: @escaping @MainActor () -> Bool = TuningPanelController.askToSaveAsDefault,
        confirmReset: @escaping @MainActor (Bool) -> ResetChoice = TuningPanelController.askToReset,
        copy: @escaping @MainActor (String) -> Void = TuningPanelController.copyToPasteboard,
        schedulesMeterTimer: Bool = true
    ) {
        self.store = store
        self.testSignal = testSignal
        self.readMeters = readMeters
        self.readPerformance = readPerformance
        self.confirmSaveAsDefault = confirmSaveAsDefault
        self.confirmReset = confirmReset
        self.copy = copy
        self.schedulesMeterTimer = schedulesMeterTimer

        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: true
        )
        meterBars = Self.meterTitles.map { _ in Self.makeMeterBar() }
        silenceLabel = NSTextField(labelWithString: "")
        performanceLabel = NSTextField(labelWithString: Self.performanceText(PerformanceReading()))
        delayLabel = NSTextField(labelWithString: Self.delayText(PerformanceReading()))
        testSignalCheckbox = NSButton(checkboxWithTitle: "Test signal", target: nil, action: nil)
        copyButton = NSButton(title: "Copy as JSON", target: nil, action: nil)
        saveDefaultButton = NSButton(title: "Save as Default…", target: nil, action: nil)
        resetButton = NSButton(title: "Reset…", target: nil, action: nil)
        groupHeaders = TuningGroup.allCases.map { group in
            let header = NSTextField(labelWithString: group.title)
            header.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
            return header
        }
        checkboxEffects = TuningGroup.allCases.compactMap(\.effect)
        effectCheckboxes = checkboxEffects.map { _ in
            let checkbox = NSButton(checkboxWithTitle: "Enabled", target: nil, action: nil)
            checkbox.controlSize = .small
            return checkbox
        }
        rows = Tuning.parameters.map { TuningRow(parameter: $0, store: store) }
        super.init()

        panel.title = "Tuning"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        // The controller owns the panel; AppKit releasing it on close would over-release it under ARC.
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.contentMinSize = Self.minimumContentSize
        panel.delegate = self

        testSignalCheckbox.target = self
        testSignalCheckbox.action = #selector(testSignalClicked(_:))
        copyButton.target = self
        copyButton.action = #selector(copyClicked(_:))
        saveDefaultButton.target = self
        saveDefaultButton.action = #selector(saveDefaultClicked(_:))
        resetButton.target = self
        resetButton.action = #selector(resetClicked(_:))
        for checkbox in effectCheckboxes {
            checkbox.target = self
            checkbox.action = #selector(effectClicked(_:))
        }
        updateTestSignalCheckbox()
        updateSaveDefaultButton()
        refreshEffectCheckboxes()

        panel.contentView = makeContent()
        panel.center()

        store.onChange = { [weak self] in
            self?.refreshRows()
            self?.refreshEffectCheckboxes()
            self?.updateSaveDefaultButton()
        }
    }

    /// Brings the app and the panel to the front, refreshes everything it shows and starts reading
    /// the meters.
    func show() {
        refreshRows()
        refreshEffectCheckboxes()
        updateSaveDefaultButton()
        updateTestSignalCheckbox()
        refreshMeters()
        NSApplication.shared.activate()
        panel.makeKeyAndOrderFront(nil)
        startMeterTimer()
    }

    /// Reads the meters and the frame times and delays once each and shows them.
    func refreshMeters() {
        let features = readMeters()
        let performance = readPerformance()
        let values = [features.level, features.bass, features.mid, features.high, features.drama]
        for (bar, value) in zip(meterBars, values) {
            bar.doubleValue = Double(value)
        }
        beatLamp = Self.beatLamp(previous: beatLamp, strongest: Double(features.beat))
        meterBars[5].doubleValue = beatLamp
        meterBars[6].doubleValue = Double(features.singing)
        meterBars[7].doubleValue = Double(features.voice)
        silenceLabel.stringValue = features.isSilent ? "Silent" : ""
        performanceLabel.stringValue = Self.performanceText(performance)
        delayLabel.stringValue = Self.delayText(performance)
    }

    /// Shows in every row the value the tuning holds.
    func refreshRows() {
        for row in rows {
            row.refresh()
        }
    }

    /// Shows in every effect's checkbox whether its switch is on, its title bold while the switch
    /// differs from the default's.
    func refreshEffectCheckboxes() {
        let fontSize = NSFont.systemFontSize(for: .small)
        for (checkbox, effect) in zip(effectCheckboxes, checkboxEffects) {
            let isOn = store.tuning[effect: effect]
            checkbox.state = isOn ? .on : .off
            checkbox.font = isOn != store.defaultTuning[effect: effect]
                ? .boldSystemFont(ofSize: fontSize)
                : .systemFont(ofSize: fontSize)
        }
    }

    // MARK: - Controls

    @objc func testSignalClicked(_ sender: Any?) {
        testSignal.set(testSignalCheckbox.state == .on)
        updateTestSignalCheckbox()
    }

    /// Sets the switch of the clicked checkbox's effect through the store, whose `onChange` refreshes
    /// the checkboxes and the rows, then shows the checkboxes again, for a click that changed nothing.
    @objc func effectClicked(_ sender: Any?) {
        guard let checkbox = sender as? NSButton,
              let index = effectCheckboxes.firstIndex(where: { $0 === checkbox })
        else { return }
        store.set(checkboxEffects[index], to: checkbox.state == .on)
        refreshEffectCheckboxes()
    }

    @objc func copyClicked(_ sender: Any?) {
        copy(store.tuning.jsonText())
    }

    @objc func saveDefaultClicked(_ sender: Any?) {
        guard confirmSaveAsDefault() else { return }
        // The store's `onChange` refreshes the rows and this button.
        store.saveAsDefault()
    }

    @objc func resetClicked(_ sender: Any?) {
        // The store's `onChange` refreshes the rows and the Save as Default button.
        switch confirmReset(store.defaultTuning != .defaults) {
        case .cancel:
            break
        case .toDefault:
            store.reset()
        case .toBaked:
            store.resetToBaked()
        }
    }

    /// Enables Save as Default only while the tuning differs from the default.
    private func updateSaveDefaultButton() {
        saveDefaultButton.isEnabled = store.tuning != store.defaultTuning
    }

    private func updateTestSignalCheckbox() {
        testSignalCheckbox.state = testSignal.isOn ? .on : .off
    }

    // MARK: - The window

    func windowWillClose(_ notification: Notification) {
        stopMeterTimer()
    }

    private func startMeterTimer() {
        guard schedulesMeterTimer, meterTimer == nil else { return }
        let timer = Timer(timeInterval: Self.meterInterval, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated { self?.refreshMeters() }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    // MARK: - Pure parts

    /// What the beat lamp shows: the strongest beat since the last reading, or what it showed last
    /// fallen by 30 per cent, whichever is the greater; and 0 once that is below 0.01.
    nonisolated static func beatLamp(previous: Double, strongest: Double) -> Double {
        let value = max(strongest, previous * 0.7)
        return value < 0.01 ? 0 : value
    }

    /// The frame rate with one decimal and the frame times in milliseconds with two, each "n/a" until
    /// it is measured: for example `60.0 frames/s · CPU 0.42 ms · GPU 1.10 ms`.
    nonisolated static func performanceText(_ reading: PerformanceReading) -> String {
        // `String(format:)` without a locale is not localised, so the separator is always a full stop.
        let rate = reading.framesPerSecond.map { String(format: "%.1f", $0) } ?? "n/a"
        let cpu = reading.cpuTime.map { String(format: "%.2f ms", $0 * 1000) } ?? "n/a"
        let gpu = reading.gpuTime.map { String(format: "%.2f ms", $0 * 1000) } ?? "n/a"
        return "\(rate) frames/s · CPU \(cpu) · GPU \(gpu)"
    }

    /// The delays from the sound to the screen in whole milliseconds, for example
    /// `Sound to screen 48 ms · beats 59 ms · worst 72 ms`; only `Sound to screen n/a` until both the
    /// delay and the beat delay are measured.
    nonisolated static func delayText(_ reading: PerformanceReading) -> String {
        guard let delay = reading.delay, let beatDelay = reading.beatDelay else { return "Sound to screen n/a" }
        let ms = PerformanceReading.milliseconds
        let worst = reading.worstBeatDelay.map(ms) ?? "n/a"
        return "Sound to screen \(ms(delay)) · beats \(ms(beatDelay)) · worst \(worst)"
    }

    /// Asks whether to save the tuning as the default, in `saveAsDefaultAlert()`. True if Save was
    /// chosen.
    static func askToSaveAsDefault() -> Bool {
        saveAsDefaultAlert().runModal() == .alertFirstButtonReturn
    }

    /// The alert that asks whether to save the tuning as the default: Save, then Cancel.
    static func saveAsDefaultAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Save the current values as the default?"
        alert.informativeText = "Reset will return to these values from now on."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// Asks whether to reset every value, in `resetAlert(hasSavedDefault:)`.
    static func askToReset(hasSavedDefault: Bool) -> ResetChoice {
        switch resetAlert(hasSavedDefault: hasSavedDefault).runModal() {
        case .alertFirstButtonReturn: return .toDefault
        case .alertThirdButtonReturn: return .toBaked
        default: return .cancel
        }
    }

    /// The alert that asks whether to reset every value: Reset, which goes back to the default, then
    /// Cancel; and, only when `hasSavedDefault`, Original Values, which goes back to the baked values.
    static func resetAlert(hasSavedDefault: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Reset every value to its default?"
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if hasSavedDefault {
            alert.informativeText = "Reset returns to the default you saved. Original Values returns to "
                + "the values the app came with, and keeps your saved default."
            alert.addButton(withTitle: "Original Values")
        } else {
            alert.informativeText = "This discards the tuning saved on this Mac."
        }
        return alert
    }

    /// Puts `text` on the general pasteboard in place of whatever was there.
    static func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Layout

    private static func makeMeterBar() -> NSLevelIndicator {
        let bar = NSLevelIndicator()
        bar.levelIndicatorStyle = .continuousCapacity
        bar.minValue = 0
        bar.maxValue = 1
        bar.warningValue = 2
        bar.criticalValue = 2
        bar.doubleValue = 0
        bar.controlSize = .small
        return bar
    }

    /// The meters, then the controls, then the sliders in a scroll view that takes the rest.
    private func makeContent() -> NSView {
        let smallFont = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))

        // Meters: a label and a bar on each line.
        let meterGrid = NSGridView(views: zip(Self.meterTitles, meterBars).map { title, bar in
            let label = NSTextField(labelWithString: title)
            label.font = smallFont
            return [label, bar]
        })
        meterGrid.rowSpacing = 4
        meterGrid.columnSpacing = 8
        meterGrid.column(at: 0).width = 48
        for bar in meterBars {
            bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }

        silenceLabel.font = smallFont
        silenceLabel.textColor = .secondaryLabelColor
        performanceLabel.font = .monospacedDigitSystemFont(ofSize: smallFont.pointSize, weight: .regular)
        performanceLabel.textColor = .secondaryLabelColor
        performanceLabel.lineBreakMode = .byTruncatingTail
        performanceLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let statusLine = NSStackView(views: [performanceLabel, NSView(), silenceLabel])
        statusLine.orientation = .horizontal
        delayLabel.font = performanceLabel.font
        delayLabel.textColor = .secondaryLabelColor
        delayLabel.lineBreakMode = .byTruncatingTail
        delayLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // The test-signal switch shares the delay's line, so the three buttons have a line to themselves.
        testSignalCheckbox.controlSize = .small
        testSignalCheckbox.font = smallFont
        let delayLine = NSStackView(views: [delayLabel, NSView(), testSignalCheckbox])
        delayLine.orientation = .horizontal

        // Controls.
        let controls = NSStackView(views: [NSView(), copyButton, saveDefaultButton, resetButton])
        controls.orientation = .horizontal

        // Sliders: each group's header, then the switch of its effect if it has one, then its rows.
        var sliderViews: [NSView] = []
        for (group, header) in zip(TuningGroup.allCases, groupHeaders) {
            if !sliderViews.isEmpty {
                sliderViews.append(Self.makeSpacer(height: 6))
            }
            sliderViews.append(header)
            if let effect = group.effect, let index = checkboxEffects.firstIndex(of: effect) {
                sliderViews.append(effectCheckboxes[index])
            }
            sliderViews.append(contentsOf: rows.filter { $0.parameter.group == group })
        }
        let sliderStack = NSStackView(views: sliderViews)
        sliderStack.orientation = .vertical
        sliderStack.alignment = .leading
        sliderStack.spacing = 2
        sliderStack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        sliderStack.translatesAutoresizingMaskIntoConstraints = false
        for row in rows {
            row.widthAnchor.constraint(equalTo: sliderStack.widthAnchor, constant: -24).isActive = true
        }

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(sliderStack)
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.documentView = document
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            sliderStack.topAnchor.constraint(equalTo: document.topAnchor),
            sliderStack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            sliderStack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            sliderStack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
        ])

        let top = NSStackView(views: [meterGrid, statusLine, delayLine, controls])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 8
        top.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 8, right: 12)
        top.translatesAutoresizingMaskIntoConstraints = false
        for view in [meterGrid, statusLine, delayLine, controls] as [NSView] {
            view.widthAnchor.constraint(equalTo: top.widthAnchor, constant: -24).isActive = true
        }

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView(frame: NSRect(origin: .zero, size: Self.contentSize))
        for view in [top, separator, scrollView] as [NSView] {
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            separator.topAnchor.constraint(equalTo: top.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        return content
    }

    private static func makeSpacer(height: CGFloat) -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.heightAnchor.constraint(equalToConstant: height).isActive = true
        return spacer
    }
}

/// A view whose origin is at the top left, so the sliders start at the top of the scroll view.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
