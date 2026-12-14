import AppKit
@testable import EyeOfTheUniverse
import Testing

@MainActor
@Test func previewWindowIsAnOrdinaryResizableWindow() {
    let window = PreviewWindow.makeWindow()
    defer { window.close() }

    #expect(window.styleMask == [.titled, .closable, .miniaturizable, .resizable])
    #expect(window.title == "Eye of the Universe Preview")
    #expect(window.contentRect(forFrameRect: window.frame).size == NSSize(width: 960, height: 600))
    #expect(window.contentMinSize == NSSize(width: 320, height: 200))
    #expect(!window.isReleasedWhenClosed)
    #expect(!window.isRestorable)
    #expect(window.level == .normal)
    #expect(window.backgroundColor == .black)
    #expect(!window.isVisible)
}
