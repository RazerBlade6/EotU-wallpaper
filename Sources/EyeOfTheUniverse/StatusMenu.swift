import AppKit
import EyeCore

/// The app's menu-bar item and its menu.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    static let startAtLoginTitle = "Start at Login"
    static let startAtLoginNeedsApprovalTitle = "Start at Login (Needs Approval…)"
    static let startAtLoginHintTitle = "Move the app to the Applications folder to use this"

    let menu: NSMenu
    /// Opens the tuning panel, through `onShowTuning`.
    let tuningItem: NSMenuItem
    /// Temporary: starts and stops the audio tap until the real Pause/Resume arrives at M6.
    let listeningItem: NSMenuItem
    let startAtLoginItem: NSMenuItem
    /// Says why Start at Login is disabled; shown only then.
    let startAtLoginHintItem: NSMenuItem

    /// Called when the tuning item is chosen.
    var onShowTuning: (@MainActor () -> Void)?

    private let listening: ListeningController
    private let loginItem: LoginItemController
    private var statusItem: NSStatusItem?

    /// Builds the menu only; `install()` puts it in the menu bar, so tests need no status item.
    init(listening: ListeningController, loginItem: LoginItemController) {
        self.listening = listening
        self.loginItem = loginItem
        menu = NSMenu()
        tuningItem = NSMenuItem(title: "Tuning…", action: #selector(showTuning(_:)), keyEquivalent: "")
        listeningItem = NSMenuItem(title: "", action: #selector(toggleListening(_:)), keyEquivalent: "")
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
        listeningItem.target = self
        startAtLoginItem.target = self
        startAtLoginHintItem.isEnabled = false
        updateListeningItem()
        updateStartAtLoginItems()
        menu.addItem(tuningItem)
        menu.addItem(listeningItem)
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

    @objc func toggleListening(_ sender: Any?) {
        listening.toggle()
        updateListeningItem()
    }

    @objc func toggleStartAtLogin(_ sender: Any?) {
        loginItem.toggle()
        updateStartAtLoginItems()
    }

    /// Listening can start without the menu (`--listen` starts it once the wallpaper has drawn),
    /// and the login item can be changed in System Settings, so both are checked each time the
    /// menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        updateListeningItem()
        updateStartAtLoginItems()
    }

    private func updateListeningItem() {
        listeningItem.title = listening.isListening ? "Stop Listening" : "Start Listening"
    }

    private func updateStartAtLoginItems() {
        let state = loginItem.state
        startAtLoginItem.state = state == .on ? .on : .off
        startAtLoginItem.title = state == .needsApproval ? Self.startAtLoginNeedsApprovalTitle : Self.startAtLoginTitle
        startAtLoginItem.isEnabled = state != .unavailable
        startAtLoginHintItem.isHidden = state != .unavailable
    }
}
