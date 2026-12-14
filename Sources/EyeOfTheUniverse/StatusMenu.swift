import AppKit
import EyeCore

/// The app's menu-bar item and its menu.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    static let pausedOnBatteryTitle = "Paused: on battery power"
    static let pausedByLowPowerModeTitle = "Paused: Low Power Mode"
    static let cannotHearAudioTitle = "Can't hear audio: check Audio Access"
    static let audioAccessTitle = "Audio Access…"
    /// The Screen & System Audio Recording page of System Settings, where the app's access to the
    /// Mac's audio is switched on and off (P18).
    static let audioAccessURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )!
    static let pauseTitle = "Pause"
    static let resumeTitle = "Resume"
    static let startAtLoginTitle = "Start at Login"
    static let startAtLoginNeedsApprovalTitle = "Start at Login (Needs Approval…)"
    static let startAtLoginHintTitle = "Move the app to the Applications folder to use this"
    static let saveStillTitle = "Save Still Image…"
    /// No ellipsis: it acts at once, with nothing more to ask.
    static let copyDiagnosticsTitle = "Copy Diagnostics"

    let menu: NSMenu
    /// Says why the app paused itself, or that it cannot hear audio; hidden when neither holds.
    let statusLineItem: NSMenuItem
    /// Opens the page of System Settings that holds the audio permission, through `onOpenAudioAccess`.
    let audioAccessItem: NSMenuItem
    /// Opens the tuning panel, through `onShowTuning`. Shown only while Option is held.
    let tuningItem: NSMenuItem
    /// Saves a still of the rest pose per display, through `onSaveStill`. Shown only while Option is
    /// held, and enabled only while `canSaveStill` says so.
    let saveStillItem: NSMenuItem
    /// Copies the diagnostics report to the clipboard, through `onCopyDiagnostics`. Shown only while
    /// Option is held, and always enabled.
    let copyDiagnosticsItem: NSMenuItem
    /// The app's version, never enabled. Shown only while Option is held.
    let versionItem: NSMenuItem
    /// Divides the Option-only items from Quit, and is hidden with them.
    let optionSeparatorItem: NSMenuItem
    /// Pause while running, Resume while paused.
    let playbackItem: NSMenuItem
    let startAtLoginItem: NSMenuItem
    /// Says why Start at Login is disabled; shown only then.
    let startAtLoginHintItem: NSMenuItem

    /// Called when the tuning item is chosen.
    var onShowTuning: (@MainActor () -> Void)?
    /// Called when the Save Still Image item is chosen.
    var onSaveStill: (@MainActor () -> Void)?
    /// Whether a still can be saved now; asked each time the menu opens.
    var canSaveStill: @MainActor () -> Bool = { false }
    /// Called when the Copy Diagnostics item is chosen.
    var onCopyDiagnostics: (@MainActor () -> Void)?
    /// Called when the Audio Access item is chosen.
    var onOpenAudioAccess: (@MainActor () -> Void)?
    /// Whether listening has raised its "can't hear audio" condition; asked each time the menu opens.
    var cannotHearAudio: @MainActor () -> Bool = { false }
    /// Whether the Option key is held; asked each time the menu opens.
    var isOptionDown: @MainActor () -> Bool = { NSEvent.modifierFlags.contains(.option) }

    private let playback: PlaybackController
    private let loginItem: LoginItemController
    private var statusItem: NSStatusItem?

    /// Builds the menu only; `install()` puts it in the menu bar, so tests need no status item.
    init(
        playback: PlaybackController,
        loginItem: LoginItemController,
        versionTitle: String = StatusMenu.versionTitle(of: .main)
    ) {
        self.playback = playback
        self.loginItem = loginItem
        menu = NSMenu()
        statusLineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        tuningItem = NSMenuItem(title: "Tuning…", action: #selector(showTuning(_:)), keyEquivalent: "")
        saveStillItem = NSMenuItem(title: Self.saveStillTitle, action: #selector(saveStill(_:)), keyEquivalent: "")
        copyDiagnosticsItem = NSMenuItem(
            title: Self.copyDiagnosticsTitle, action: #selector(copyDiagnostics(_:)), keyEquivalent: ""
        )
        versionItem = NSMenuItem(title: versionTitle, action: nil, keyEquivalent: "")
        optionSeparatorItem = .separator()
        playbackItem = NSMenuItem(title: "", action: #selector(togglePlayback(_:)), keyEquivalent: "")
        startAtLoginItem = NSMenuItem(
            title: Self.startAtLoginTitle, action: #selector(toggleStartAtLogin(_:)), keyEquivalent: ""
        )
        startAtLoginHintItem = NSMenuItem(title: Self.startAtLoginHintTitle, action: nil, keyEquivalent: "")
        audioAccessItem = NSMenuItem(
            title: Self.audioAccessTitle, action: #selector(openAudioAccess(_:)), keyEquivalent: ""
        )
        super.init()

        menu.delegate = self
        // Each item's enabled state is set by hand: the status line, the hint and the version
        // never act, Start at Login is disabled by `updateStartAtLoginItems()`, Save Still Image
        // follows `canSaveStill`, and every other item keeps the default, enabled.
        menu.autoenablesItems = false
        tuningItem.target = self
        saveStillItem.target = self
        copyDiagnosticsItem.target = self
        playbackItem.target = self
        startAtLoginItem.target = self
        audioAccessItem.target = self
        statusLineItem.isEnabled = false
        startAtLoginHintItem.isEnabled = false
        versionItem.isEnabled = false
        saveStillItem.isEnabled = canSaveStill()
        updatePlaybackItems()
        updateStartAtLoginItems()
        setOptionItemsShown(false)
        menu.addItem(statusLineItem)
        menu.addItem(playbackItem)
        menu.addItem(.separator())
        menu.addItem(startAtLoginItem)
        menu.addItem(startAtLoginHintItem)
        menu.addItem(audioAccessItem)
        menu.addItem(.separator())
        // The Option-only items.
        menu.addItem(tuningItem)
        menu.addItem(saveStillItem)
        menu.addItem(copyDiagnosticsItem)
        menu.addItem(versionItem)
        menu.addItem(optionSeparatorItem)
        // No target: the action goes up the responder chain to the application.
        menu.addItem(
            withTitle: "Quit \(AppIdentity.name)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
    }

    func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        let image = MenuBarGlyph.image()
        image.accessibilityDescription = AppIdentity.name
        item.button?.image = image

        item.menu = menu
        statusItem = item
        updateIcon()
    }

    /// The playback state changed, perhaps without the menu (power pauses and resumes by itself):
    /// the icon is dimmed while paused, and the items follow.
    func playbackStateChanged() {
        updateIcon()
        updatePlaybackItems()
    }

    /// Whether the icon is drawn dimmed: while paused, by the user or by power (P11).
    var isIconDimmed: Bool { playback.isPaused }

    /// The status line for `state` with `power`: why the app paused itself, or the warning that it
    /// cannot hear audio, or `nil` when neither holds. With both power restrictions in force,
    /// battery is the one named. The warning is for a running wallpaper only: a paused one is not
    /// listening.
    static func statusLine(state: PlaybackState, power: PowerConditions, cannotHearAudio: Bool) -> String? {
        switch state {
        case .pausedByPower: power.onBattery ? pausedOnBatteryTitle : pausedByLowPowerModeTitle
        case .pausedByUser: nil
        case .running: cannotHearAudio ? cannotHearAudioTitle : nil
        }
    }

    /// The version line for a short version and a build number, as in the bundle's Info.plist.
    nonisolated static func versionTitle(shortVersion: String?, build: String?) -> String {
        guard let shortVersion, !shortVersion.isEmpty else { return "Version unknown" }
        guard let build, !build.isEmpty else { return "Version \(shortVersion)" }
        return "Version \(shortVersion) (\(build))"
    }

    /// The version line for `bundle`.
    nonisolated static func versionTitle(of bundle: Bundle) -> String {
        versionTitle(
            shortVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    @objc func showTuning(_ sender: Any?) {
        onShowTuning?()
    }

    @objc func saveStill(_ sender: Any?) {
        onSaveStill?()
    }

    @objc func copyDiagnostics(_ sender: Any?) {
        onCopyDiagnostics?()
    }

    @objc func togglePlayback(_ sender: Any?) {
        if playback.isPaused {
            playback.resume()
        } else {
            playback.pause()
        }
        playbackStateChanged()
    }

    @objc func openAudioAccess(_ sender: Any?) {
        onOpenAudioAccess?()
    }

    @objc func toggleStartAtLogin(_ sender: Any?) {
        loginItem.toggle()
        updateStartAtLoginItems()
    }

    /// Power can pause and resume the wallpaper without the menu, listening raises and clears its
    /// condition by itself, and the login item can be changed in System Settings, so all three are
    /// checked each time the menu opens. So is the Option key: the hidden items are shown when the
    /// icon is clicked with Option held, and do not follow the key while the menu is open. So is
    /// whether a still can be saved, which waits for the distance field and for a save under way.
    func menuNeedsUpdate(_ menu: NSMenu) {
        updatePlaybackItems()
        updateStartAtLoginItems()
        saveStillItem.isEnabled = canSaveStill()
        setOptionItemsShown(isOptionDown())
    }

    private func setOptionItemsShown(_ shown: Bool) {
        for item in [tuningItem, saveStillItem, copyDiagnosticsItem, versionItem, optionSeparatorItem] {
            item.isHidden = !shown
        }
    }

    private func updatePlaybackItems() {
        playbackItem.title = playback.isPaused ? Self.resumeTitle : Self.pauseTitle
        let line = Self.statusLine(
            state: playback.state, power: playback.machine.power, cannotHearAudio: cannotHearAudio()
        )
        statusLineItem.title = line ?? ""
        statusLineItem.isHidden = line == nil
    }

    private func updateIcon() {
        statusItem?.button?.appearsDisabled = isIconDimmed
    }

    private func updateStartAtLoginItems() {
        let state = loginItem.state
        startAtLoginItem.state = state == .on ? .on : .off
        startAtLoginItem.title = state == .needsApproval ? Self.startAtLoginNeedsApprovalTitle : Self.startAtLoginTitle
        startAtLoginItem.isEnabled = state != .unavailable
        startAtLoginHintItem.isHidden = state != .unavailable
    }
}
