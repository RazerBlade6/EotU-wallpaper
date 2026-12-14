import AppKit
import EyeCore

/// The app's menu-bar item and its menu.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    static let pauseTitle = "Pause"
    static let resumeTitle = "Resume"
    static let startAtLoginTitle = "Start at Login"
    static let startAtLoginNeedsApprovalTitle = "Start at Login (Needs Approval…)"
    static let startAtLoginHintTitle = "Move the app to the Applications folder to use this"

    let menu: NSMenu
    /// Opens the tuning panel, through `onShowTuning`.
    let tuningItem: NSMenuItem
    /// Pause while running, Resume while paused.
    let playbackItem: NSMenuItem
    let startAtLoginItem: NSMenuItem
    /// Says why Start at Login is disabled; shown only then.
    let startAtLoginHintItem: NSMenuItem

    /// Called when the tuning item is chosen.
    var onShowTuning: (@MainActor () -> Void)?

    private let playback: PlaybackController
    private let loginItem: LoginItemController
    private var statusItem: NSStatusItem?

    /// Builds the menu only; `install()` puts it in the menu bar, so tests need no status item.
    init(playback: PlaybackController, loginItem: LoginItemController) {
        self.playback = playback
        self.loginItem = loginItem
        menu = NSMenu()
        tuningItem = NSMenuItem(title: "Tuning…", action: #selector(showTuning(_:)), keyEquivalent: "")
        playbackItem = NSMenuItem(title: "", action: #selector(togglePlayback(_:)), keyEquivalent: "")
        startAtLoginItem = NSMenuItem(
            title: Self.startAtLoginTitle, action: #selector(toggleStartAtLogin(_:)), keyEquivalent: ""
        )
        startAtLoginHintItem = NSMenuItem(title: Self.startAtLoginHintTitle, action: nil, keyEquivalent: "")
        super.init()

        menu.delegate = self
        // Each item's enabled state is set by hand: Start at Login and its hint are disabled
        // by `updateStartAtLoginItems()`, and every other item keeps the default, enabled.
        menu.autoenablesItems = false
        tuningItem.target = self
        playbackItem.target = self
        startAtLoginItem.target = self
        startAtLoginHintItem.isEnabled = false
        updatePlaybackItem()
        updateStartAtLoginItems()
        menu.addItem(tuningItem)
        menu.addItem(playbackItem)
        menu.addItem(.separator())
        menu.addItem(startAtLoginItem)
        menu.addItem(startAtLoginHintItem)
        menu.addItem(.separator())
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

        // The system "eye" symbol is a placeholder until the real glyph arrives in M6.5.1.
        let image = NSImage(systemSymbolName: "eye", accessibilityDescription: AppIdentity.name)
        image?.isTemplate = true
        item.button?.image = image

        item.menu = menu
        statusItem = item
    }

    @objc func showTuning(_ sender: Any?) {
        onShowTuning?()
    }

    @objc func togglePlayback(_ sender: Any?) {
        if playback.isPaused {
            playback.resume()
        } else {
            playback.pause()
        }
        updatePlaybackItem()
    }

    @objc func toggleStartAtLogin(_ sender: Any?) {
        loginItem.toggle()
        updateStartAtLoginItems()
    }

    /// Power can pause and resume the wallpaper without the menu, and the login item can be changed
    /// in System Settings, so both are checked each time the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        updatePlaybackItem()
        updateStartAtLoginItems()
    }

    private func updatePlaybackItem() {
        playbackItem.title = playback.isPaused ? Self.resumeTitle : Self.pauseTitle
    }

    private func updateStartAtLoginItems() {
        let state = loginItem.state
        startAtLoginItem.state = state == .on ? .on : .off
        startAtLoginItem.title = state == .needsApproval ? Self.startAtLoginNeedsApprovalTitle : Self.startAtLoginTitle
        startAtLoginItem.isEnabled = state != .unavailable
        startAtLoginHintItem.isHidden = state != .unavailable
    }
}
