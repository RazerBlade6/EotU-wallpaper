import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusMenu: StatusMenu?
    private var windowManager: WallpaperWindowManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusMenu = StatusMenu()

        let manager = WallpaperWindowManager()
        manager.start()
        windowManager = manager
    }
}
