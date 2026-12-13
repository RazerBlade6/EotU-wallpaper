import AppKit
import EyeCore

/// The app's menu-bar item and its menu.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    let menu: NSMenu
    /// Temporary: starts and stops the audio tap until the real Pause/Resume arrives at M6.
    let listeningItem: NSMenuItem

    private let listening: ListeningController
    private var statusItem: NSStatusItem?

    /// Builds the menu only; `install()` puts it in the menu bar, so tests need no status item.
    init(listening: ListeningController) {
        self.listening = listening
        menu = NSMenu()
        listeningItem = NSMenuItem(title: "", action: #selector(toggleListening(_:)), keyEquivalent: "")
        super.init()

        menu.delegate = self
        listeningItem.target = self
        updateListeningItem()
        menu.addItem(listeningItem)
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

    @objc func toggleListening(_ sender: Any?) {
        listening.toggle()
        updateListeningItem()
    }

    /// Listening can stop by itself, after a rebuild fails twice, so the title is checked again
    /// each time the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        updateListeningItem()
    }

    private func updateListeningItem() {
        listeningItem.title = listening.isListening ? "Stop Listening" : "Start Listening"
    }
}
