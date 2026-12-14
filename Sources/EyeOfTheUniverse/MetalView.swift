import AppKit
import EyeCore
import EyeRender
import Metal
import QuartzCore
import os

/// A window's content: a `CAMetalLayer` drawn once per display-link callback, at 60 fps, from the scene
/// as it is at that moment.
@MainActor
final class MetalView: NSView {
    /// The drawable format. Fixed rather than probed: 10-bit keeps dark gradients from banding (PLAN 4.12).
    nonisolated static let pixelFormat: MTLPixelFormat = .bgr10a2Unorm

    /// Every frame on every display is paced to this rate (P05).
    static let frameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)

    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "render")

    let displayID: CGDirectDisplayID
    private let renderer: Renderer
    private let scene: @MainActor (Double) -> SceneState
    private let printsStats: Bool

    private var displayLink: CADisplayLink?
    private var closeObserver: (any NSObjectProtocol)?
    private var callbacks = FrameRateMeter()
    private var frames = FrameRateMeter()
    /// The time from the start of each drawn frame's callback to just after its commit.
    private var cpuTimes = FrameTimeMeter()
    /// The time the GPU spent on each drawn frame, recorded when its command buffer completes.
    private var gpuTimes = FrameTimeMeter()
    private var lastStatsTimestamp: Double?
    private var lastDrawable: (format: MTLPixelFormat, width: Int, height: Int)?
    private var lastFailure: String?

    /// Every frame committed on this view since it was made. Never reset.
    private(set) var framesDrawn = 0

    /// True while the wallpaper on this display is hidden: the display link is paused, not
    /// invalidated, and resumes where it left off. A link made while suspended starts paused.
    var isSuspended = false {
        didSet {
            guard isSuspended != oldValue else { return }
            displayLink?.isPaused = isSuspended
            if !isSuspended {
                // Fresh measurements, so the hidden gap is not reported as one long interval.
                callbacks = FrameRateMeter()
                frames = FrameRateMeter()
                cpuTimes = FrameTimeMeter()
                gpuTimes = FrameTimeMeter()
                lastStatsTimestamp = nil
            }
        }
    }

    /// The frame rate and the mean CPU and GPU times of the frames drawn over the last second.
    var performance: PerformanceReading {
        PerformanceReading(framesPerSecond: frames.rate, cpuTime: cpuTimes.average, gpuTime: gpuTimes.average)
    }

    /// Whether the display link is paused, or `nil` when there is none. For tests.
    var isDisplayLinkPaused: Bool? { displayLink?.isPaused }

    /// `scene` is read once per frame, with the display link's target timestamp of the frame being
    /// drawn, in seconds. `printsStats` turns on the once-a-second line on standard output.
    init(
        displayID: CGDirectDisplayID,
        renderer: Renderer,
        scene: @escaping @MainActor (Double) -> SceneState,
        printsStats: Bool = false
    ) {
        self.displayID = displayID
        self.renderer = renderer
        self.scene = scene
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
        link.isPaused = isSuspended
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
            let commandBuffer = try renderer.encodeFrame(scene: scene(timestamp), into: drawable.texture)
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
        } catch {
            let reason = (error as? RendererError)?.description ?? error.localizedDescription
            // Logged once per distinct failure, not once per frame.
            if reason != lastFailure {
                Self.logger.error(
                    "Display \(self.displayID, privacy: .public): frame failed: \(reason, privacy: .public)"
                )
                lastFailure = reason
            }
        }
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
