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
    private var visibility: VisibilityMonitor?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments.dropFirst()
        let printsStats = arguments.contains("--stats")

        // Listening never starts by itself; only the menu item or `--listen` starts it.
        // `--no-rebuild` is for trials: triggers are printed but the tap is left as it is.
        let listening = ListeningController(
            tap: AudioTap(),
            printsStats: printsStats,
            rebuildsOnTriggers: !arguments.contains("--no-rebuild")
        )
        listening.observeWorkspace()
        self.listening = listening
        // A development flag, for trials that should need no click. Use it through `open` only:
        // macOS raises the permission prompt against whatever launched the process.
        if arguments.contains("--listen") {
            listening.start()
        }
        // Only reads the status at launch: registering by itself on first launch comes at M6.5.3.
        let loginItem = LoginItemController(
            service: MainAppLoginItem(),
            isEligibleLocation: AppLocation.currentAppIsEligible(),
            printsStats: printsStats
        )
        loginItem.reportLaunch()
        // Built after the start, so the item's title is right from the beginning.
        let menu = StatusMenu(listening: listening, loginItem: loginItem)
        menu.install()
        statusMenu = menu

        let manager = WallpaperWindowManager(makeContentView: Self.makeContentViewFactory(printsStats: printsStats))
        // `--no-suspend` is for trials: hidden and visible are printed but no display link is paused.
        // Without a Metal view (the plain black windows) there is nothing to suspend and no frames.
        let visibility = VisibilityMonitor(
            displays: { [weak manager] in manager.map { Array($0.windows.keys) } ?? [] },
            isWindowVisible: { [weak manager] display in
                manager?.windows[display]?.occlusionState.contains(.visible) ?? false
            },
            setSuspended: { [weak manager] display, suspended in
                (manager?.windows[display]?.contentView as? MetalView)?.isSuspended = suspended
            },
            framesDrawn: { [weak manager] display in
                (manager?.windows[display]?.contentView as? MetalView)?.framesDrawn ?? 0
            },
            suspends: !arguments.contains("--no-suspend"),
            printsStats: printsStats
        )
        manager.onWindowsChanged = { [weak visibility] in visibility?.refresh() }
        manager.start()
        windowManager = manager
        visibility.observe()
        visibility.refresh()
        self.visibility = visibility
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
