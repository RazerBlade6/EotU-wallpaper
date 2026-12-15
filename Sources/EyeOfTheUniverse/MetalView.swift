import AppKit
import EyeCore
import EyeRender
import Metal
import QuartzCore

/// A window's content: a `CAMetalLayer` drawn once per display-link callback, at 60 fps, from the scene
/// as it is at that moment.
@MainActor
final class MetalView: NSView {
    /// The drawable format. Fixed rather than probed: 10-bit keeps dark gradients from banding (PLAN 4.12).
    nonisolated static let pixelFormat: MTLPixelFormat = .bgr10a2Unorm

    /// Every frame on every display is paced to this rate (P05).
    static let frameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)

    private static let logger = AppLog(category: "render")

    let displayID: CGDirectDisplayID
    private let renderer: Renderer
    private let scene: @MainActor (Double) -> SceneState
    private let soundTiming: @MainActor () -> SoundTiming?
    private let isAtRest: @MainActor () -> Bool
    private let printsStats: Bool

    private var displayLink: CADisplayLink?
    private var closeObserver: (any NSObjectProtocol)?
    private var callbacks = FrameRateMeter()
    private var frames = FrameRateMeter()
    /// The time from the start of each drawn frame's callback to just after its commit.
    private var cpuTimes = FrameTimeMeter()
    /// The time the GPU spent on each drawn frame, recorded when its command buffer completes.
    private var gpuTimes = FrameTimeMeter()
    /// The time from the sound to each shown frame built from it, recorded when the frame is shown.
    private var delays = FrameTimeMeter()
    /// The same for a beat, which is confirmed one hop later.
    private var beatDelays = FrameTimeMeter()
    private var lastStatsTimestamp: Double?
    private var lastDrawable: (format: MTLPixelFormat, width: Int, height: Int)?
    private var lastFailure: String?

    /// Every frame committed on this view since it was made. Never reset.
    private(set) var framesDrawn = 0

    /// True while the wallpaper on this display is hidden: the display link is paused, not
    /// invalidated, and resumes where it left off. A link made while suspended starts paused.
    /// Ending the suspension forgets the still, so a paused view shows the rest pose afresh.
    var isSuspended = false {
        didSet {
            guard isSuspended != oldValue else { return }
            if !isSuspended {
                hasShownStill = false
            }
            applyLinkRule()
        }
    }

    /// True while playback is paused. The view goes on drawing until it has shown one frame of the
    /// rest pose, then pauses its link. Setting it, to either value, forgets the still.
    var isPlaybackPaused = false {
        didSet {
            hasShownStill = false
            applyLinkRule()
        }
    }

    /// True once, while playback is paused, the view has drawn a frame of the rest pose.
    private(set) var hasShownStill = false

    /// Whether the link is paused by the rule, for either reason. A link made now starts so.
    private var isLinkPausedByRule = false

    /// True when the link is not paused for either reason.
    var isDrawing: Bool { !isLinkPausedByRule }

    /// The link is paused while the view is suspended, or while playback is paused and the still
    /// has been shown.
    nonisolated static func linkIsPaused(isSuspended: Bool, isPlaybackPaused: Bool, hasShownStill: Bool) -> Bool {
        isSuspended || (isPlaybackPaused && hasShownStill)
    }

    /// Pauses or runs the link by the rule. When it goes from paused to running the meters start
    /// fresh, so the gap is not reported as one long interval.
    private func applyLinkRule() {
        let paused = Self.linkIsPaused(
            isSuspended: isSuspended, isPlaybackPaused: isPlaybackPaused, hasShownStill: hasShownStill
        )
        displayLink?.isPaused = paused
        if isLinkPausedByRule && !paused {
            callbacks = FrameRateMeter()
            frames = FrameRateMeter()
            cpuTimes = FrameTimeMeter()
            gpuTimes = FrameTimeMeter()
            delays = FrameTimeMeter()
            beatDelays = FrameTimeMeter()
            lastStatsTimestamp = nil
        }
        isLinkPausedByRule = paused
    }

    /// A frame has been committed; `sceneAtRest` says whether its scene was the rest pose. While
    /// playback is paused, a frame of the rest pose is the still, and the link pauses after it. A
    /// frame drawn without the distance field is black, so it does not count.
    func frameDrawn(sceneAtRest: Bool) {
        guard isPlaybackPaused, sceneAtRest, renderer.hasDistanceField else { return }
        hasShownStill = true
        applyLinkRule()
    }

    /// Forgets the still, so a paused view draws one more frame of the rest pose and pauses again.
    /// Called on a tuning change; a resize and the end of a suspension forget the still too.
    func redrawStill() {
        hasShownStill = false
        applyLinkRule()
    }

    /// The frame rate, the mean CPU and GPU times of the frames drawn over the last second, and the
    /// mean delays from the sound to the frames shown and the worst for a beat.
    var performance: PerformanceReading {
        PerformanceReading(
            framesPerSecond: frames.rate,
            cpuTime: cpuTimes.average,
            gpuTime: gpuTimes.average,
            delay: delays.average,
            beatDelay: beatDelays.average,
            worstBeatDelay: beatDelays.worst
        )
    }

    /// What the diagnostics report says about this view.
    var diagnostics: ViewDiagnostics {
        ViewDiagnostics(
            drawable: lastDrawable.map {
                ViewDiagnostics.Drawable(format: Self.name(of: $0.format), width: $0.width, height: $0.height)
            },
            framesPerSecond: frames.rate,
            cpuTime: cpuTimes.average,
            worstCPUTime: cpuTimes.worst,
            gpuTime: gpuTimes.average,
            worstGPUTime: gpuTimes.worst,
            isSuspended: isSuspended,
            isPlaybackPaused: isPlaybackPaused,
            isDrawing: isDrawing
        )
    }

    /// Whether the display link is paused, or `nil` when there is none. For tests.
    var isDisplayLinkPaused: Bool? { displayLink?.isPaused }

    /// `scene` is read once per frame, with the display link's target timestamp of the frame being
    /// drawn, in seconds, and `soundTiming` and `isAtRest` straight after it, for when the sound
    /// behind that scene arrived and whether it is the rest pose. `printsStats` turns on the
    /// once-a-second lines on standard output.
    init(
        displayID: CGDirectDisplayID,
        renderer: Renderer,
        scene: @escaping @MainActor (Double) -> SceneState,
        soundTiming: @escaping @MainActor () -> SoundTiming? = { nil },
        isAtRest: @escaping @MainActor () -> Bool = { false },
        printsStats: Bool = false
    ) {
        self.displayID = displayID
        self.renderer = renderer
        self.scene = scene
        self.soundTiming = soundTiming
        self.isAtRest = isAtRest
        self.printsStats = printsStats
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MetalView is not loaded from a nib")
    }

    // The link retains its target, so in practice it is already gone by now; this is a safety net.
    isolated deinit {
        displayLink?.invalidate()
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
    }

    var metalLayer: CAMetalLayer {
        // makeBackingLayer() always returns a CAMetalLayer.
        layer as! CAMetalLayer
    }

    override var isOpaque: Bool { true }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = renderer.device
        layer.pixelFormat = Self.pixelFormat
        layer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        layer.isOpaque = true
        layer.framebufferOnly = true
        layer.wantsExtendedDynamicRangeContent = false
        return layer
    }

    // MARK: - Drawable size

    /// The drawable size for a view of `size` points at `scale` pixels per point.
    ///
    /// Rounded to the nearest whole pixel, and never below 1 x 1: a zero-sized layer has no drawables.
    nonisolated static func drawableSize(for size: CGSize, scale: CGFloat) -> CGSize {
        CGSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? 1
        metalLayer.contentsScale = scale
        let size = Self.drawableSize(for: bounds.size, scale: scale)
        if metalLayer.drawableSize != size {
            metalLayer.drawableSize = size
            // The old still no longer fills the drawable.
            redrawStill()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    // MARK: - Display link

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
        // A closed window keeps its views, so closing would not otherwise stop the link.
        if let newWindow {
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: newWindow,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopDisplayLink() }
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
        if window == nil {
            stopDisplayLink()
        } else {
            startDisplayLink()
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = Self.frameRateRange
        link.isPaused = Self.linkIsPaused(
            isSuspended: isSuspended, isPlaybackPaused: isPlaybackPaused, hasShownStill: hasShownStill
        )
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let callbackStart = CACurrentMediaTime()
        let timestamp = link.targetTimestamp
        callbacks.record(timestamp)
        defer { printStatsIfDue(at: timestamp) }

        guard let drawable = metalLayer.nextDrawable() else { return }
        do {
            let frameScene = scene(timestamp)
            let timing = soundTiming()
            let sceneAtRest = isAtRest()
            let commandBuffer = try renderer.encodeFrame(scene: frameScene, into: drawable.texture)
            // Runs on a Metal thread when the frame reaches the screen: only plain values cross to
            // the main actor.
            drawable.addPresentedHandler { [weak self] shown in
                let presentedTime = shown.presentedTime
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.recordDelay(timing: timing, presentedTime: presentedTime, targetTimestamp: timestamp)
                    }
                }
            }
            commandBuffer.present(drawable)
            // Runs on a Metal thread: only the GPU time crosses to the main actor.
            commandBuffer.addCompletedHandler { [weak self] buffer in
                guard buffer.status == .completed else { return }
                let gpuTime = buffer.gpuEndTime - buffer.gpuStartTime
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.gpuTimes.record(gpuTime, at: timestamp)
                    }
                }
            }
            commandBuffer.commit()
            cpuTimes.record(CACurrentMediaTime() - callbackStart, at: timestamp)
            framesDrawn += 1
            frames.record(timestamp)
            lastDrawable = (drawable.texture.pixelFormat, drawable.texture.width, drawable.texture.height)
            lastFailure = nil
            frameDrawn(sceneAtRest: sceneAtRest)
        } catch {
            let reason = (error as? RendererError)?.description ?? error.localizedDescription
            // Logged once per distinct failure, not once per frame.
            if reason != lastFailure {
                Self.logger.error(
                    "Display \(self.displayID): frame failed: \(reason)"
                )
                lastFailure = reason
            }
        }
    }

    /// Records the delays from the sound described by `timing` to the frame drawn for `targetTimestamp`,
    /// shown at `presentedTime`, or at `targetTimestamp` when that is not above 0, as it is not for a
    /// frame that was never shown. Records nothing with delays out of range. A frame without a timing
    /// was not built from sound that can be timed (not listening, a broken stream or silence), so it
    /// forgets the delays recorded so far: they read as unmeasured instead of going stale.
    func recordDelay(timing: SoundTiming?, presentedTime: Double, targetTimestamp: Double) {
        guard let timing else {
            delays = FrameTimeMeter()
            beatDelays = FrameTimeMeter()
            return
        }
        let shown = presentedTime > 0 ? presentedTime : targetTimestamp
        guard let delay = timing.delays(shownAt: shown) else { return }
        delays.record(delay.steady, at: targetTimestamp)
        beatDelays.record(delay.beat, at: targetTimestamp)
    }

    // MARK: - Stats

    private func printStatsIfDue(at timestamp: Double) {
        guard printsStats else { return }
        guard let last = lastStatsTimestamp else {
            lastStatsTimestamp = timestamp
            return
        }
        guard timestamp - last >= 1 else { return }
        lastStatsTimestamp = timestamp

        let line = Self.statsLine(
            displayID: displayID,
            callbacks: callbacks,
            frames: frames,
            screenMaximum: window?.screen?.maximumFramesPerSecond,
            drawable: lastDrawable
        )
        // Written straight to the descriptor: unbuffered, so nothing is lost when the process is killed.
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
        let timeLine = Self.timeStatsLine(
            displayID: displayID,
            cpuTime: cpuTimes.average,
            worstCPUTime: cpuTimes.worst,
            gpuTime: gpuTimes.average,
            worstGPUTime: gpuTimes.worst
        )
        if let timeLine {
            FileHandle.standardOutput.write(Data((timeLine + "\n").utf8))
        }
        if let delayLine = Self.delayStatsLine(displayID: displayID, performance: performance) {
            FileHandle.standardOutput.write(Data((delayLine + "\n").utf8))
        }
    }

    /// The mean and the worst CPU and GPU time of the frames drawn over the last second, in
    /// milliseconds, as `display 1 time: CPU 0.31 ms (worst 0.52), GPU 1.48 ms (worst 2.71)`; `nil`
    /// without both means. A worst that is missing reads `n/a`.
    nonisolated static func timeStatsLine(
        displayID: CGDirectDisplayID,
        cpuTime: Double?,
        worstCPUTime: Double?,
        gpuTime: Double?,
        worstGPUTime: Double?
    ) -> String? {
        guard let cpuTime, let gpuTime else { return nil }
        func ms(_ seconds: Double) -> String { String(format: "%.2f", seconds * 1000) }
        let worstCPU = worstCPUTime.map(ms) ?? "n/a"
        let worstGPU = worstGPUTime.map(ms) ?? "n/a"
        return "display \(displayID) time: CPU \(ms(cpuTime)) ms (worst \(worstCPU)), "
            + "GPU \(ms(gpuTime)) ms (worst \(worstGPU))"
    }

    /// The delays from the sound to the screen, in whole milliseconds, as
    /// `display 1 delay: 48 ms, beats 59 ms, worst 72 ms`; `nil` without a delay and a beat delay.
    nonisolated static func delayStatsLine(displayID: CGDirectDisplayID, performance: PerformanceReading) -> String? {
        guard let delay = performance.delay, let beatDelay = performance.beatDelay else { return nil }
        let ms = PerformanceReading.milliseconds
        let worst = performance.worstBeatDelay.map(ms) ?? "n/a"
        return "display \(displayID) delay: \(ms(delay)), beats \(ms(beatDelay)), worst \(worst)"
    }

    static func statsLine(
        displayID: CGDirectDisplayID,
        callbacks: FrameRateMeter,
        frames: FrameRateMeter,
        screenMaximum: Int?,
        drawable: (format: MTLPixelFormat, width: Int, height: Int)?
    ) -> String {
        func rate(_ value: Double?) -> String {
            value.map { String(format: "%.1f", $0) } ?? "n/a"
        }
        let interval: String
        if let shortest = callbacks.shortestInterval, let longest = callbacks.longestInterval {
            interval = String(format: "%.1f–%.1f ms", shortest * 1000, longest * 1000)
        } else {
            interval = "n/a"
        }
        let screen = screenMaximum.map { "\($0) Hz" } ?? "n/a"
        let drawableText = drawable.map { "\(name(of: $0.format)) \($0.width)x\($0.height)" } ?? "none"
        return "display \(displayID): \(rate(callbacks.rate)) callbacks/s, \(rate(frames.rate)) frames/s, "
            + "interval \(interval), screen max \(screen), drawable \(drawableText)"
    }

    /// A readable name for the formats a drawable can have.
    nonisolated static func name(of format: MTLPixelFormat) -> String {
        switch format {
        case .bgr10a2Unorm: "bgr10a2Unorm"
        case .bgra8Unorm: "bgra8Unorm"
        case .bgra8Unorm_srgb: "bgra8Unorm_srgb"
        case .rgba16Float: "rgba16Float"
        case .rgb10a2Unorm: "rgb10a2Unorm"
        case .bgr10_xr: "bgr10_xr"
        case .bgr10_xr_srgb: "bgr10_xr_srgb"
        case .bgra10_xr: "bgra10_xr"
        case .bgra10_xr_srgb: "bgra10_xr_srgb"
        default: "pixel format \(format.rawValue)"
        }
    }
}

/// What the diagnostics report says about one view: its last drawable, and how it is keeping up
/// over the last second. Times are in seconds; each value is `nil` until measured.
struct ViewDiagnostics: Sendable, Equatable {
    /// The last drawable drawn into, its format by name.
    struct Drawable: Sendable, Equatable {
        var format: String
        var width: Int
        var height: Int
    }

    /// `nil` until a frame has been drawn.
    var drawable: Drawable?
    var framesPerSecond: Double?
    var cpuTime: Double?
    var worstCPUTime: Double?
    var gpuTime: Double?
    var worstGPUTime: Double?
    var isSuspended: Bool
    var isPlaybackPaused: Bool
    /// Neither suspended nor paused for playback with its still shown.
    var isDrawing: Bool
}
