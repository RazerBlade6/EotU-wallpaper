import AppKit

/// The ordinary, resizable window that `--window` draws the scene in instead of the desktop: for
/// watching the renderer at any size and aspect ratio without touching the wallpaper.
enum PreviewWindow {
    static let title = "Eye of the Universe Preview"
    /// In points.
    static let contentSize = NSSize(width: 960, height: 600)
    static let minimumContentSize = NSSize(width: 320, height: 200)

    /// Builds the preview window. It is not put on screen.
    @MainActor
    static func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.contentMinSize = minimumContentSize
        window.level = .normal
        window.backgroundColor = .black
        // The app delegate owns the window; AppKit releasing it on close would over-release it under ARC.
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        return window
    }
}
