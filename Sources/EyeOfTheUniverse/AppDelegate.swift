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
    private var deferredListen: DeferredStart?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments.dropFirst()
        let printsStats = arguments.contains("--stats")
        // `--test-signal` feeds the analysis a synthetic track instead of the system audio, without
        // making a sound or touching Core Audio.
        let usesTestSignal = arguments.contains("--test-signal")

        // Listening never starts by itself; only the menu item, `--listen` or `--test-signal` starts it.
        // `--no-rebuild` is for trials: triggers are printed but the tap is left as it is.
        let tap: any AudioTapping = usesTestSignal ? TestSignalTap() : AudioTap()
        let listening = ListeningController(
            tap: tap,
            printsStats: printsStats,
            rebuildsOnTriggers: !arguments.contains("--no-rebuild")
        )
        if usesTestSignal && printsStats {
            ListeningController.writeToStandardOutput("audio: test signal in place of the tap")
        }
        listening.observeWorkspace()
        self.listening = listening
        // Only reads the status at launch: registering by itself on first launch comes at M6.5.3.
        let loginItem = LoginItemController(
            service: MainAppLoginItem(),
            isEligibleLocation: AppLocation.currentAppIsEligible(),
            printsStats: printsStats
        )
        loginItem.reportLaunch()
        // The menu sets its listening item's title each time it opens, so it is right whenever
        // listening starts.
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

        // `--listen` is a development flag, for trials that should need no click. Use it through
        // `open` only: macOS raises the permission prompt against whatever launched the process. The
        // first start blocks the main thread while that prompt is up, so it waits until a window has
        // drawn, or two seconds, whichever comes first. The test signal needs no permission, so it
        // has no reason to wait for a click either, and starts the same way.
        if arguments.contains("--listen") || usesTestSignal {
            let deferred = DeferredStart(
                isReady: { [weak manager] in
                    manager?.windows.values.contains { window in
                        ((window.contentView as? MetalView)?.framesDrawn ?? 0) > 0
                    } ?? false
                },
                action: { [weak listening] in
                    listening?.start()
                }
            )
            deferred.begin()
            deferredListen = deferred
        }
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
