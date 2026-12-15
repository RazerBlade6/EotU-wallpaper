import AppKit
import EyeCore
import EyeRender
@testable import EyeOfTheUniverse
import Metal
import QuartzCore
import Testing

// The tests down to the suspension section put no view in a window, so they start no display link.

@MainActor
private func makeView() throws -> (MetalView, Renderer) {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let renderer = try Renderer(device: device)
    return (MetalView(displayID: 7, renderer: renderer, scene: { _ in .rest }), renderer)
}

@MainActor
@Test func metalViewIsBackedByAConfiguredMetalLayer() throws {
    let (view, renderer) = try makeView()
    #expect(view.wantsLayer)
    let layer = try #require(view.layer as? CAMetalLayer)
    #expect(layer.device === renderer.device)
    #expect(layer.pixelFormat == .bgr10a2Unorm)
    #expect(MetalView.pixelFormat == .bgr10a2Unorm)
    #expect(layer.colorspace?.name == CGColorSpace.displayP3)
    #expect(layer.isOpaque)
    #expect(view.isOpaque)
    #expect(layer.framebufferOnly)
    #expect(!layer.wantsExtendedDynamicRangeContent)
    #expect(view.displayID == 7)
    #expect(view.window == nil)
}

@MainActor
@Test func theDiagnosticsOfAViewThatHasDrawnNothingAreAllUnmeasured() throws {
    let (view, _) = try makeView()
    #expect(view.diagnostics == ViewDiagnostics(
        drawable: nil,
        framesPerSecond: nil,
        cpuTime: nil,
        worstCPUTime: nil,
        gpuTime: nil,
        worstGPUTime: nil,
        isSuspended: false,
        isPlaybackPaused: false,
        isDrawing: true
    ))

    // Paused, a view goes on drawing until it has shown its still.
    view.isPlaybackPaused = true
    #expect(view.diagnostics.isPlaybackPaused)
    #expect(view.diagnostics.isDrawing)
    view.isSuspended = true
    #expect(view.diagnostics.isSuspended)
    #expect(!view.diagnostics.isDrawing)
    #expect(view.diagnostics.drawable == nil)
}

@MainActor
@Test func metalViewAsksForSixtyFramesPerSecond() {
    let range = MetalView.frameRateRange
    #expect(range.minimum == 60)
    #expect(range.maximum == 60)
    #expect(range.preferred == 60)
}

@Test func drawableSizeIsBoundsTimesScale() {
    #expect(MetalView.drawableSize(for: CGSize(width: 1800, height: 1169), scale: 2) == CGSize(width: 3600, height: 2338))
    #expect(MetalView.drawableSize(for: CGSize(width: 1920, height: 1080), scale: 1) == CGSize(width: 1920, height: 1080))
}

@Test func drawableSizeRoundsToTheNearestPixel() {
    #expect(MetalView.drawableSize(for: CGSize(width: 100.2, height: 50.3), scale: 2) == CGSize(width: 200, height: 101))
    #expect(MetalView.drawableSize(for: CGSize(width: 10.5, height: 10.49), scale: 1) == CGSize(width: 11, height: 10))
}

@Test func drawableSizeIsNeverEmpty() {
    #expect(MetalView.drawableSize(for: .zero, scale: 2) == CGSize(width: 1, height: 1))
    #expect(MetalView.drawableSize(for: CGSize(width: 0.2, height: 300), scale: 1) == CGSize(width: 1, height: 300))
}

@MainActor
@Test func resizingTheViewResizesTheDrawable() throws {
    let (view, _) = try makeView()
    view.setFrameSize(NSSize(width: 320, height: 200))
    // Outside a window the scale is 1.
    #expect(view.metalLayer.drawableSize == CGSize(width: 320, height: 200))
}

@Test func pixelFormatNames() {
    #expect(MetalView.name(of: .bgr10a2Unorm) == "bgr10a2Unorm")
    #expect(MetalView.name(of: .bgra8Unorm) == "bgra8Unorm")
}

@MainActor
@Test func statsLineHasTheAgreedShape() {
    var callbacks = FrameRateMeter()
    var frames = FrameRateMeter()
    for i in 0...60 {
        callbacks.record(Double(i) / 60)
        frames.record(Double(i) / 60)
    }
    let line = MetalView.statsLine(
        displayID: 1,
        callbacks: callbacks,
        frames: frames,
        screenMaximum: 120,
        drawable: (.bgr10a2Unorm, 3600, 2338)
    )
    #expect(line == "display 1: 60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, screen max 120 Hz, drawable bgr10a2Unorm 3600x2338")

    let empty = MetalView.statsLine(
        displayID: 2, callbacks: FrameRateMeter(), frames: FrameRateMeter(), screenMaximum: nil, drawable: nil
    )
    #expect(empty == "display 2: n/a callbacks/s, n/a frames/s, interval n/a, screen max n/a, drawable none")
}

// MARK: - Suspension

// Unlike the tests above, these put the view in a window, so a display link is made. The window
// is never shown, and closing it at the end of each test stops the link.

@MainActor
private func makeWindow() -> NSWindow {
    WallpaperWindowManager.makeWindow(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
}

@MainActor
@Test func aNewViewIsNotSuspendedAndHasDrawnNothing() throws {
    let (view, _) = try makeView()
    #expect(!view.isSuspended)
    #expect(view.framesDrawn == 0)
    #expect(view.isDisplayLinkPaused == nil)
}

@MainActor
@Test func suspendingPausesTheLinkAndResumingUnpausesIt() throws {
    let (view, _) = try makeView()
    let window = makeWindow()
    defer { window.close() }
    window.contentView = view
    #expect(view.isDisplayLinkPaused == false)

    view.isSuspended = true
    #expect(view.isDisplayLinkPaused == true)

    view.isSuspended = false
    #expect(view.isDisplayLinkPaused == false)
    #expect(view.framesDrawn == 0)

    window.close()
    #expect(view.isDisplayLinkPaused == nil)
}

@MainActor
@Test func aViewSuspendedBeforeItHasAWindowStartsWithAPausedLink() throws {
    let (view, _) = try makeView()
    view.isSuspended = true
    #expect(view.isDisplayLinkPaused == nil)

    let window = makeWindow()
    defer { window.close() }
    window.contentView = view
    #expect(view.isDisplayLinkPaused == true)

    view.isSuspended = false
    #expect(view.isDisplayLinkPaused == false)
}

// MARK: - Playback pause

@Test func theLinkIsPausedWhenSuspendedOrWhenPausedWithTheStillShown() {
    for suspended in [false, true] {
        for paused in [false, true] {
            for still in [false, true] {
                let expected = suspended || (paused && still)
                #expect(
                    MetalView.linkIsPaused(isSuspended: suspended, isPlaybackPaused: paused, hasShownStill: still)
                        == expected,
                    "suspended \(suspended), paused \(paused), still \(still)"
                )
            }
        }
    }
}

/// Gives the renderer a distance field: a blank texture of the right format and size.
@MainActor
private func giveDistanceField(to renderer: Renderer) throws {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: DistanceFieldTexture.pixelFormat,
        width: renderer.geometry.width,
        height: renderer.geometry.height,
        mipmapped: false
    )
    let texture = try #require(renderer.device.makeTexture(descriptor: descriptor))
    try renderer.setDistanceField(texture)
    #expect(renderer.hasDistanceField)
}

@MainActor
@Test func aNewViewIsNotPausedForPlaybackAndIsDrawing() throws {
    let (view, _) = try makeView()
    #expect(!view.isPlaybackPaused)
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)
}

@MainActor
@Test func onlyAFrameOfTheRestPoseWhilePausedWithTheFieldIsTheStill() throws {
    let (view, renderer) = try makeView()

    // Without the distance field the frame is black, so it is not the still.
    view.isPlaybackPaused = true
    view.frameDrawn(sceneAtRest: true)
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)

    try giveDistanceField(to: renderer)
    // Not paused for playback: no still.
    view.isPlaybackPaused = false
    view.frameDrawn(sceneAtRest: true)
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)

    // Paused, but the scene is still easing to rest.
    view.isPlaybackPaused = true
    view.frameDrawn(sceneAtRest: false)
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)

    view.frameDrawn(sceneAtRest: true)
    #expect(view.hasShownStill)
    #expect(!view.isDrawing)
}

@MainActor
@Test func settingThePauseOrRedrawingForgetsTheStill() throws {
    let (view, renderer) = try makeView()
    try giveDistanceField(to: renderer)
    view.isPlaybackPaused = true
    view.frameDrawn(sceneAtRest: true)
    #expect(view.hasShownStill)

    view.redrawStill()
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)

    view.frameDrawn(sceneAtRest: true)
    #expect(view.hasShownStill)
    // Set again to the same value, it still forgets the still.
    view.isPlaybackPaused = true
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)

    view.frameDrawn(sceneAtRest: true)
    view.isPlaybackPaused = false
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)
}

@MainActor
@Test func isDrawingFollowsBothReasons() throws {
    let (view, renderer) = try makeView()
    try giveDistanceField(to: renderer)
    view.isSuspended = true
    #expect(!view.isDrawing)
    view.isPlaybackPaused = true
    view.frameDrawn(sceneAtRest: true)
    // Ending the suspension forgets the still, so the view draws until it has shown it again.
    view.isSuspended = false
    #expect(view.isDrawing)
    view.frameDrawn(sceneAtRest: true)
    #expect(!view.isDrawing)
    view.isPlaybackPaused = false
    #expect(view.isDrawing)
}

@MainActor
@Test func thePlaybackPausePausesTheLinkOnlyAfterTheStill() throws {
    let (view, renderer) = try makeView()
    try giveDistanceField(to: renderer)
    let window = makeWindow()
    defer { window.close() }
    window.contentView = view

    view.isPlaybackPaused = true
    #expect(view.isDisplayLinkPaused == false)
    view.frameDrawn(sceneAtRest: true)
    #expect(view.isDisplayLinkPaused == true)

    // Ending a suspension forgets the still: the link runs until it has been shown again.
    view.isSuspended = true
    #expect(view.isDisplayLinkPaused == true)
    view.isSuspended = false
    #expect(view.isDisplayLinkPaused == false)
    view.frameDrawn(sceneAtRest: true)
    #expect(view.isDisplayLinkPaused == true)

    view.redrawStill()
    #expect(view.isDisplayLinkPaused == false)
    view.frameDrawn(sceneAtRest: true)
    #expect(view.isDisplayLinkPaused == true)

    view.isPlaybackPaused = false
    #expect(view.isDisplayLinkPaused == false)
}

@MainActor
@Test func aViewPutInAWindowWithTheStillShownDrawsItAgain() throws {
    let (view, renderer) = try makeView()
    try giveDistanceField(to: renderer)
    view.isPlaybackPaused = true
    view.frameDrawn(sceneAtRest: true)
    #expect(view.isDisplayLinkPaused == nil)

    // The window gives the view its size, and a new drawable size forgets the still.
    let window = makeWindow()
    defer { window.close() }
    window.contentView = view
    #expect(view.isDisplayLinkPaused == false)
    view.frameDrawn(sceneAtRest: true)
    #expect(view.isDisplayLinkPaused == true)

    view.isPlaybackPaused = false
    #expect(view.isDisplayLinkPaused == false)
}

@MainActor
@Test func aLinkMadeWhilePausedWithoutTheStillRunsUntilItIsShown() throws {
    let (view, renderer) = try makeView()
    try giveDistanceField(to: renderer)
    view.isPlaybackPaused = true

    let window = makeWindow()
    defer { window.close() }
    window.contentView = view
    #expect(view.isDisplayLinkPaused == false)
    view.frameDrawn(sceneAtRest: true)
    #expect(view.isDisplayLinkPaused == true)
}

// MARK: - Redrawing the still

@MainActor
@Test func endingASuspensionForgetsTheStill() throws {
    let (view, renderer) = try makeView()
    try giveDistanceField(to: renderer)
    view.isPlaybackPaused = true
    view.frameDrawn(sceneAtRest: true)
    #expect(view.hasShownStill)

    // Beginning a suspension, or setting it to what it already is, keeps the still.
    view.isSuspended = true
    view.isSuspended = true
    #expect(view.hasShownStill)

    view.isSuspended = false
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)

    view.frameDrawn(sceneAtRest: true)
    view.isSuspended = false
    #expect(view.hasShownStill)
}

@MainActor
@Test func resizingTheDrawableForgetsTheStill() throws {
    let (view, renderer) = try makeView()
    try giveDistanceField(to: renderer)
    view.setFrameSize(NSSize(width: 320, height: 200))
    view.isPlaybackPaused = true
    view.frameDrawn(sceneAtRest: true)
    #expect(view.hasShownStill)

    // The same size again leaves the drawable, and the still, as they are.
    view.setFrameSize(NSSize(width: 320, height: 200))
    #expect(view.hasShownStill)
    // So does a size that rounds to the same drawable.
    view.setFrameSize(NSSize(width: 320.2, height: 200))
    #expect(view.hasShownStill)

    view.setFrameSize(NSSize(width: 640, height: 400))
    #expect(view.metalLayer.drawableSize == CGSize(width: 640, height: 400))
    #expect(!view.hasShownStill)
    #expect(view.isDrawing)
}

@MainActor
@Test func resizingTheWindowRunsAPausedLinkForOneMoreStill() throws {
    let (view, renderer) = try makeView()
    try giveDistanceField(to: renderer)
    let window = makeWindow()
    defer { window.close() }
    window.contentView = view
    view.isPlaybackPaused = true
    view.frameDrawn(sceneAtRest: true)
    #expect(view.isDisplayLinkPaused == true)

    window.setContentSize(NSSize(width: 128, height: 96))
    #expect(view.isDisplayLinkPaused == false)
    view.frameDrawn(sceneAtRest: true)
    #expect(view.isDisplayLinkPaused == true)
}

// MARK: - Sound to screen

private let delayTiming = SoundTiming(soundTime: 10, windowCentre: 0.02, hop: 0.01)

@MainActor
@Test func aShownFrameRecordsItsDelays() throws {
    let (view, _) = try makeView()
    view.recordDelay(timing: delayTiming, presentedTime: 10.03, targetTimestamp: 10.02)
    let performance = view.performance
    #expect(abs(try #require(performance.delay) - 0.05) <= 1e-12)
    #expect(abs(try #require(performance.beatDelay) - 0.06) <= 1e-12)
    #expect(abs(try #require(performance.worstBeatDelay) - 0.06) <= 1e-12)
}

@MainActor
@Test func withoutAPresentedTimeTheTargetTimestampIsUsed() throws {
    let (view, _) = try makeView()
    view.recordDelay(timing: delayTiming, presentedTime: 0, targetTimestamp: 10.02)
    #expect(abs(try #require(view.performance.delay) - 0.04) <= 1e-12)
}

@MainActor
@Test func noTimingOrNoDelaysRecordNothing() throws {
    let (view, _) = try makeView()
    view.recordDelay(timing: nil, presentedTime: 10.03, targetTimestamp: 10.02)
    view.recordDelay(timing: delayTiming, presentedTime: 9.99, targetTimestamp: 9.98)
    #expect(view.performance.delay == nil)
    #expect(view.performance.beatDelay == nil)
    #expect(view.performance.worstBeatDelay == nil)
}

@MainActor
@Test func twoRecordingsGiveTheAverageAndTheWorst() throws {
    let (view, _) = try makeView()
    view.recordDelay(timing: delayTiming, presentedTime: 10.03, targetTimestamp: 10.02)
    view.recordDelay(timing: delayTiming, presentedTime: 10.05, targetTimestamp: 10.04)
    let performance = view.performance
    #expect(abs(try #require(performance.delay) - 0.06) <= 1e-12)
    #expect(abs(try #require(performance.beatDelay) - 0.07) <= 1e-12)
    #expect(abs(try #require(performance.worstBeatDelay) - 0.08) <= 1e-12)
}

@MainActor
@Test func aFrameWithoutATimingForgetsTheDelays() throws {
    let (view, _) = try makeView()
    view.recordDelay(timing: delayTiming, presentedTime: 10.03, targetTimestamp: 10.02)
    // A presented time before the sound records nothing, and leaves what was recorded.
    view.recordDelay(timing: delayTiming, presentedTime: 9.99, targetTimestamp: 10.03)
    #expect(view.performance.delay != nil)
    view.recordDelay(timing: nil, presentedTime: 10.05, targetTimestamp: 10.04)
    #expect(view.performance.delay == nil)
    #expect(view.performance.beatDelay == nil)
    #expect(view.performance.worstBeatDelay == nil)
}

@Test func timeStatsLineHasTheAgreedShape() {
    let line = MetalView.timeStatsLine(
        displayID: 1, cpuTime: 0.00031, worstCPUTime: 0.00052, gpuTime: 0.00148, worstGPUTime: 0.00271
    )
    #expect(line == "display 1 time: CPU 0.31 ms (worst 0.52), GPU 1.48 ms (worst 2.71)")
    let withoutWorst = MetalView.timeStatsLine(
        displayID: 1, cpuTime: 0.00031, worstCPUTime: nil, gpuTime: 0.00148, worstGPUTime: nil
    )
    #expect(withoutWorst == "display 1 time: CPU 0.31 ms (worst n/a), GPU 1.48 ms (worst n/a)")
    #expect(MetalView.timeStatsLine(displayID: 1, cpuTime: nil, worstCPUTime: nil, gpuTime: 0.00148, worstGPUTime: 0.00271) == nil)
    #expect(MetalView.timeStatsLine(displayID: 1, cpuTime: 0.00031, worstCPUTime: 0.00052, gpuTime: nil, worstGPUTime: nil) == nil)
}

@Test func delayStatsLineHasTheAgreedShape() {
    let reading = PerformanceReading(delay: 0.0481, beatDelay: 0.0587, worstBeatDelay: 0.0716)
    #expect(MetalView.delayStatsLine(displayID: 1, performance: reading) == "display 1 delay: 48 ms, beats 59 ms, worst 72 ms")
    #expect(MetalView.delayStatsLine(displayID: 1, performance: PerformanceReading(beatDelay: 0.0587)) == nil)
    #expect(MetalView.delayStatsLine(displayID: 1, performance: PerformanceReading(delay: 0.0481)) == nil)
}
