import AppKit
import EyeCore

/// The app's menu-bar item and its menu.
@MainActor
final class StatusMenu {
    private let statusItem: NSStatusItem

    init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        // The system "eye" symbol is a placeholder until the real glyph arrives in M6.5.1.
        let image = NSImage(systemSymbolName: "eye", accessibilityDescription: AppIdentity.name)
        image?.isTemplate = true
        statusItem.button?.image = image

        statusItem.menu = StatusMenu.makeMenu()
    }

    static func makeMenu() -> NSMenu {
        let menu = NSMenu()
        // No target: the action goes up the responder chain to the application.
        menu.addItem(
            withTitle: "Quit \(AppIdentity.name)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        return menu
    }
}
