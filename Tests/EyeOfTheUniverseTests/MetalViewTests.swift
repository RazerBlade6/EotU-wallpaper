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
