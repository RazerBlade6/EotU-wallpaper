import AppKit
import EyeCore
import EyeRender
import Metal
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "render")

    private var statusMenu: StatusMenu?
    private var listening: ListeningController?
    private var windowManager: WallpaperWindowManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let printsStats = CommandLine.arguments.dropFirst().contains("--stats")

        // Listening never starts by itself here; only the menu item starts it.
        let listening = ListeningController(tap: AudioTap(), printsStats: printsStats)
        self.listening = listening
        let menu = StatusMenu(listening: listening)
        menu.install()
        statusMenu = menu

        let manager = WallpaperWindowManager(makeContentView: Self.makeContentViewFactory(printsStats: printsStats))
        manager.start()
        windowManager = manager
    }

    /// Releases the tap, the aggregate device and the IOProc rather than leaving them to process exit.
    func applicationWillTerminate(_ notification: Notification) {
        listening?.stop()
    }

    /// One renderer shared by every display's view. `nil`, so the windows stay plain black,
    /// if Metal is unavailable or the renderer cannot be built.
    private static func makeContentViewFactory(printsStats: Bool) -> WallpaperWindowManager.ContentViewFactory? {
        guard let device = MTLCreateSystemDefaultDevice() else {
            logger.error("No Metal device is available; showing plain black windows.")
            return nil
        }
        let renderer: TestPatternRenderer
        do {
            renderer = try TestPatternRenderer(device: device)
            try renderer.preparePipeline(for: MetalView.pixelFormat)
        } catch {
            let reason = (error as? ShaderLibraryError)?.description
                ?? (error as? TestPatternRendererError)?.description
                ?? error.localizedDescription
            logger.error("Could not build the renderer; showing plain black windows: \(reason, privacy: .public)")
            return nil
        }
        return { display in
            MetalView(displayID: display, renderer: renderer, printsStats: printsStats)
        }
    }
}
