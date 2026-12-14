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
    /// The tuning the user has set, applied to the scene and the analysis and kept on disk.
    private(set) var tuningStore: TuningStore?
    /// Swaps the real tap and the test signal under the listening controller.
    private(set) var testSignalSwitch: TestSignalSwitch?
    private(set) var sceneDriver: SceneDriver?
    /// The tuning panel, made the first time it is shown.
    private var tuningPanel: TuningPanelController?
    private var windowManager: WallpaperWindowManager?
    private var visibility: VisibilityMonitor?
    /// Reads the power source and Low Power Mode, and with `--stats` prints their changes.
    private(set) var powerMonitor: PowerMonitor?
    private var deferredListen: DeferredStart?
    private var distanceField: DistanceFieldLoader?
    private var previewWindow: NSWindow?
    private var previewCloseObserver: (any NSObjectProtocol)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The distance field's stats line says how far into launch it was ready.
        let launchStart = ContinuousClock.now
        let arguments = CommandLine.arguments.dropFirst()
        let printsStats = arguments.contains("--stats")
        // `--test-signal` feeds the analysis a synthetic track instead of the system audio, without
        // making a sound or touching Core Audio.
        let usesTestSignal = arguments.contains("--test-signal")

        // The tuning comes first: the scene and the analysis start from it. Its changes reach them
        // through the delegate, since they are made after it.
        let store = TuningStore(
            fileURL: TuningStore.defaultURL,
            apply: { [weak self] tuning in self?.sceneDriver?.tuning = tuning },
            applyAnalysis: { [weak self] analysis in self?.listening?.analysis = analysis }
        )
        tuningStore = store

        // Listening never starts by itself; only the menu item, `--listen` or `--test-signal` starts it.
        // `--no-rebuild` is for trials: triggers are printed but the tap is left as it is.
        let tap: any AudioTapping = usesTestSignal ? TestSignalTap() : AudioTap()
        let listening = ListeningController(
            tap: tap,
            printsStats: printsStats,
            rebuildsOnTriggers: !arguments.contains("--no-rebuild"),
            analysis: store.tuning.analysis
        )
        if usesTestSignal && printsStats {
            ListeningController.writeToStandardOutput("audio: test signal in place of the tap")
        }
        listening.observeWorkspace()
        self.listening = listening
        // The other tap is made only when the switch first needs it, so with `--test-signal` no
        // `AudioTap` is made unless the test signal is turned off.
        testSignalSwitch = TestSignalSwitch(
            listening: listening,
            isOn: usesTestSignal,
            currentTap: tap,
            makeRealTap: { AudioTap() },
            makeTestTap: { TestSignalTap() }
        )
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
        menu.onShowTuning = { [weak self] in self?.showTuningPanel() }
        menu.install()
        statusMenu = menu

        // The shaders are compiled here, on the main thread; the distance field is made in the
        // background, and the views draw black until it arrives.
        let renderer = Self.makeRenderer()
        if let renderer {
            let loader = DistanceFieldLoader(
                renderer: renderer,
                device: renderer.device,
                printsStats: printsStats,
                launchStart: launchStart
            )
            loader.start()
            distanceField = loader
        }
        // One scene for every display, moved on by whichever view draws next, which reads the audio
        // as it does so.
        let driver = SceneDriver(
            live: LiveScene(director: Director(tuning: store.tuning, atRest: true)),
            printsStats: printsStats,
            readSoundTiming: { [weak listening] in listening?.soundTiming }
        ) { [weak listening] in
            listening?.readFeatures() ?? .silent
        }
        driver.sparkReach = Self.sparkReach(covering: WallpaperWindowManager.currentDisplays())
        sceneDriver = driver
        // Without a renderer the windows are plain black.
        var makeContentView: WallpaperWindowManager.ContentViewFactory?
        if let renderer {
            makeContentView = { display in
                MetalView(
                    displayID: display,
                    renderer: renderer,
                    scene: { timestamp in driver.scene(at: timestamp) },
                    soundTiming: { driver.soundTiming },
                    printsStats: printsStats
                )
            }
        }

        // Only reports for now: pausing on battery comes with the playback controller at M6.3.
        let power = PowerMonitor(printsStats: printsStats)
        power.start()
        powerMonitor = power

        if arguments.contains("--window") {
            // One ordinary window instead of the desktop windows, and nothing to watch for visibility.
            // The display ID only labels the stats lines and logs. The sparks' reach is the one set
            // above, from the displays at launch.
            showPreviewWindow(contentView: makeContentView?(CGMainDisplayID()))
        } else {
            startWallpaper(
                makeContentView: makeContentView,
                suspends: !arguments.contains("--no-suspend"),
                printsStats: printsStats
            )
        }

        // `--listen` is a development flag, for trials that should need no click. Use it through
        // `open` only: macOS raises the permission prompt against whatever launched the process. The
        // first start blocks the main thread while that prompt is up, so it waits until a window has
        // drawn, or two seconds, whichever comes first. The test signal needs no permission, so it
        // has no reason to wait for a click either, and starts the same way.
        if arguments.contains("--listen") || usesTestSignal {
            let deferred = DeferredStart(
                isReady: { [weak self] in self?.hasDrawnAFrame ?? false },
                action: { [weak listening] in
                    listening?.start()
                }
            )
            deferred.begin()
            deferredListen = deferred
        }

        // `--tuning` opens the tuning panel at launch, as its menu item does.
        if arguments.contains("--tuning") {
            showTuningPanel()
        }
    }

    /// Shows the tuning panel, making it the first time.
    func showTuningPanel() {
        if tuningPanel == nil {
            guard let tuningStore, let testSignalSwitch else { return }
            tuningPanel = TuningPanelController(
                store: tuningStore,
                testSignal: testSignalSwitch,
                readMeters: { [weak self] in self?.sceneDriver?.takeMeterReading() ?? .silent },
                readPerformance: { [weak self] in self?.performanceReading() ?? PerformanceReading() }
            )
        }
        tuningPanel?.show()
    }

    /// Releases the tap, the aggregate device and the IOProc rather than leaving them to process exit.
    /// Also saves a tuning change still waiting for its save.
    func applicationWillTerminate(_ notification: Notification) {
        tuningStore?.flush()
        listening?.stop()
    }

    /// The slowest of the views that are drawing: the desktop windows' that are not suspended, and
    /// the preview window's.
    func performanceReading() -> PerformanceReading {
        var views = windowManager?.windows.values.compactMap { $0.contentView as? MetalView } ?? []
        if let preview = previewWindow?.contentView as? MetalView {
            views.append(preview)
        }
        return PerformanceReading.slowest(of: views.filter { !$0.isSuspended }.map(\.performance))
    }

    /// Keeps one window behind the desktop icons on every display, and pauses the ones hidden.
    private func startWallpaper(
        makeContentView: WallpaperWindowManager.ContentViewFactory?,
        suspends: Bool,
        printsStats: Bool
    ) {
        let manager = WallpaperWindowManager(makeContentView: makeContentView)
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
            suspends: suspends,
            printsStats: printsStats
        )
        // The windows follow the displays, and the sparks' reach follows them too.
        manager.onWindowsChanged = { [weak visibility, weak self] in
            visibility?.refresh()
            self?.sceneDriver?.sparkReach = Self.sparkReach(covering: WallpaperWindowManager.currentDisplays())
        }
        manager.start()
        windowManager = manager
        visibility.observe()
        visibility.refresh()
        self.visibility = visibility
    }

    /// Shows the `--window` preview, centred and in front. Closing it quits the app.
    private func showPreviewWindow(contentView: NSView?) {
        let window = PreviewWindow.makeWindow()
        if let contentView {
            window.contentView = contentView
        }
        previewCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        previewWindow = window
    }

    /// Whether any view, on the desktop or in the preview, has drawn a frame yet.
    private var hasDrawnAFrame: Bool {
        if let view = previewWindow?.contentView as? MetalView, view.framesDrawn > 0 {
            return true
        }
        return windowManager?.windows.values.contains { window in
            ((window.contentView as? MetalView)?.framesDrawn ?? 0) > 0
        } ?? false
    }

    /// The sparks' reach that takes them past the furthest corner of every display of `displays`,
    /// from the displays' frames.
    private static func sparkReach(covering displays: [CGDirectDisplayID: CGRect]) -> Float {
        ParticleSettings.reach(
            coveringDisplaySizes: displays.values.map { SIMD2(Double($0.width), Double($0.height)) }
        )
    }

    /// One renderer shared by every view, with its pipeline built for the drawable. `nil`, so the
    /// windows stay plain black, if Metal is unavailable or the renderer cannot be built.
    private static func makeRenderer() -> Renderer? {
        guard let device = MTLCreateSystemDefaultDevice() else {
            logger.error("No Metal device is available; showing plain black windows.")
            return nil
        }
        do {
            let renderer = try Renderer(device: device)
            try renderer.preparePipeline(for: MetalView.pixelFormat)
            return renderer
        } catch {
            let reason = (error as? ShaderLibraryError)?.description
                ?? (error as? RendererError)?.description
                ?? error.localizedDescription
            logger.error("Could not build the renderer; showing plain black windows: \(reason, privacy: .public)")
            return nil
        }
    }
}
