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
    /// Runs and pauses the wallpaper: the scene's rest, the views' drawing and listening.
    private(set) var playback: PlaybackController?
    private var distanceField: DistanceFieldLoader?
    /// Saves the stills of the rest pose that the menu's Save Still Image item asks for.
    private var stillExporter: StillExporter?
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
        // `--no-listen` is for trials from a terminal: macOS raises the permission prompt against
        // whatever launched the process, so nothing is listened to at all.
        let listens = !arguments.contains("--no-listen")

        // The tuning comes first: the scene and the analysis start from it. Its changes reach them
        // through the delegate, since they are made after it. A paused view redraws its still so
        // the change shows.
        let store = TuningStore(
            fileURL: TuningStore.defaultURL,
            apply: { [weak self] tuning in
                self?.sceneDriver?.tuning = tuning
                for view in self?.metalViews ?? [] {
                    view.redrawStill()
                }
            },
            applyAnalysis: { [weak self] analysis in self?.listening?.analysis = analysis }
        )
        tuningStore = store

        // Listening is started and stopped by the playback controller, on the test signal as on the
        // real tap. `--no-rebuild` is for trials: triggers are printed but the tap is left as it is.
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
        // Starting at login is the default: the first launch from an Applications folder registers.
        let loginItem = LoginItemController(
            service: MainAppLoginItem(),
            isEligibleLocation: AppLocation.currentAppIsEligible(),
            printsStats: printsStats
        )
        loginItem.reportLaunch()
        loginItem.registerAtFirstLaunch(record: .stored(in: .standard))

        // The power is read first: the playback controller starts from it, paused if it is restricted.
        let power = PowerMonitor(printsStats: printsStats)
        power.start()
        powerMonitor = power
        // The scene and the views are reached through `self`, since they are made after it.
        let playback = PlaybackController(
            power: power.conditions,
            collaborators: PlaybackController.Collaborators(
                setResting: { [weak self] resting in self?.sceneDriver?.isResting = resting },
                isSceneAtRest: { [weak self] in self?.sceneDriver?.isAtRest ?? true },
                settleAtOnce: { [weak self] in self?.sceneDriver?.settleAtOnce() },
                restEaseOut: { [weak self] in self?.sceneDriver?.tuning.restEaseOut ?? Tuning.defaults.restEaseOut },
                setViewsPaused: { [weak self] paused in
                    for view in self?.metalViews ?? [] {
                        view.isPlaybackPaused = paused
                    }
                },
                startListening: { [weak listening] in _ = listening?.start() },
                stopListening: { [weak listening] in listening?.stop() },
                hasDrawnAFrame: { [weak self] in self?.hasDrawnAFrame ?? false }
            ),
            listens: listens,
            printsStats: printsStats
        )
        power.onChange = { [weak playback] conditions in playback?.powerChanged(conditions) }
        self.playback = playback

        // The menu sets its items each time it opens; the icon is told of every change of state,
        // so it dims and brightens when power pauses and resumes without the menu.
        let menu = StatusMenu(playback: playback, loginItem: loginItem)
        menu.onShowTuning = { [weak self] in self?.showTuningPanel() }
        menu.cannotHearAudio = { [weak listening] in listening?.cannotHearAudio ?? false }
        menu.onOpenAudioAccess = { NSWorkspace.shared.open(StatusMenu.audioAccessURL) }
        menu.install()
        playback.onStateChanged = { [weak menu] _ in menu?.playbackStateChanged() }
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
        driver.onSettled = { [weak playback] in playback?.sceneSettled() }
        sceneDriver = driver
        // The stills are of the rest pose for the tuning in use. Without a renderer, or until the
        // distance field arrives, the menu item is disabled.
        let exporter = StillExporter(
            renderer: renderer,
            collaborators: StillExporter.Collaborators(
                displays: StillExporter.screenDisplays,
                restScene: { [weak driver] in driver?.tuning.restScene ?? Tuning.defaults.restScene },
                chooseFolder: StillExporter.chooseFolderInPanel,
                write: StillExporter.writeAtomically,
                reveal: StillExporter.revealInFinder,
                showFailure: StillExporter.showFailureAlert,
                runInBackground: StillExporter.runOnGlobalQueue,
                runOnMain: StillExporter.runOnMainQueue,
                now: { ProcessInfo.processInfo.systemUptime }
            ),
            printsStats: printsStats
        )
        menu.onSaveStill = { [weak exporter] in exporter?.save() }
        menu.canSaveStill = { [weak exporter] in exporter?.canSave ?? false }
        stillExporter = exporter
        // Without a renderer the windows are plain black. A view made while paused (a display
        // plugged in) starts paused, and shows the still before its link stops.
        var makeContentView: WallpaperWindowManager.ContentViewFactory?
        if let renderer {
            makeContentView = { [weak playback] display in
                let view = MetalView(
                    displayID: display,
                    renderer: renderer,
                    scene: { timestamp in driver.scene(at: timestamp) },
                    soundTiming: { driver.soundTiming },
                    isAtRest: { driver.isAtRest },
                    printsStats: printsStats
                )
                view.isPlaybackPaused = playback?.isPaused ?? false
                return view
            }
        }

        if arguments.contains("--window") {
            // One ordinary window instead of the desktop windows, and nothing to watch for visibility.
            // The display ID only labels the stats lines and logs. The sparks' reach is the one set
            // above, from the displays at launch.
            showPreviewWindow(contentView: makeContentView?(CGMainDisplayID()))
        } else {
            startWallpaper(
                playback: playback,
                makeContentView: makeContentView,
                suspends: !arguments.contains("--no-suspend"),
                printsStats: printsStats
            )
        }

        // Running, listening starts by itself once a window has drawn, or after two seconds; paused
        // by power, the scene rests and the views show the still.
        playback.start()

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

    /// The slowest of the views that are drawing: neither suspended nor paused for playback.
    func performanceReading() -> PerformanceReading {
        PerformanceReading.slowest(of: metalViews.filter(\.isDrawing).map(\.performance))
    }

    /// Every Metal view: the desktop windows' and the preview window's.
    private var metalViews: [MetalView] {
        var views = windowManager?.windows.values.compactMap { $0.contentView as? MetalView } ?? []
        if let preview = previewWindow?.contentView as? MetalView {
            views.append(preview)
        }
        return views
    }

    /// Keeps one window behind the desktop icons on every display, and pauses the ones hidden.
    /// Listening follows whether any display is visible.
    private func startWallpaper(
        playback: PlaybackController,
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
        // Set before the first refresh, so a launch with nothing visible is reported.
        visibility.onAnyVisibleChanged = { [weak playback] anyVisible in
            playback?.displaysVisibleChanged(anyVisible)
        }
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
