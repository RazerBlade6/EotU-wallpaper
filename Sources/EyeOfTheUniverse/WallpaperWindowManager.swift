import AppKit
import CoreGraphics
import EyeCore
import os

/// What has to change to bring the wallpaper windows in line with the displays.
///
/// Pure value logic, so the matching rules can be tested without any windows. It is computed
/// against the windows' actual frames, so a window macOS moved during a display change is put back.
struct DisplayDiff: Equatable {
    /// A window that exists but sits in the wrong place.
    struct Reframe: Equatable {
        let display: CGDirectDisplayID
        let frame: CGRect
    }

    /// Displays that have no window yet, in ascending order.
    let create: [CGDirectDisplayID]
    /// Windows whose display is gone, in ascending order.
    let close: [CGDirectDisplayID]
    /// Windows whose frame differs from their display's, in ascending order of display.
    let reframe: [Reframe]

    init(displays: [CGDirectDisplayID: CGRect], windows: [CGDirectDisplayID: CGRect]) {
        create = displays.keys.filter { windows[$0] == nil }.sorted()
        close = windows.keys.filter { displays[$0] == nil }.sorted()
        reframe = displays.keys.sorted().compactMap { display in
            guard let current = windows[display], let target = displays[display], current != target else {
                return nil
            }
            return Reframe(display: display, frame: target)
        }
    }

    var isEmpty: Bool {
        create.isEmpty && close.isEmpty && reframe.isEmpty
    }
}

/// Keeps one black, borderless window behind the desktop icons on every display.
@MainActor
final class WallpaperWindowManager {
    /// Reads the current displays and their frames, in global screen coordinates.
    typealias DisplaySource = @MainActor () -> [CGDirectDisplayID: CGRect]
    /// Puts a newly created window on screen.
    typealias Presenter = @MainActor (NSWindow) -> Void
    /// Makes the content view for a new window on the given display; `nil` keeps the default one.
    typealias ContentViewFactory = @MainActor (CGDirectDisplayID) -> NSView?

    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "windows")

    private(set) var windows: [CGDirectDisplayID: NSWindow] = [:]

    /// Called at the end of a `sync()` that created, closed or re-framed at least one window.
    var onWindowsChanged: (() -> Void)?

    private let displays: DisplaySource
    private let present: Presenter
    private let makeContentView: ContentViewFactory?
    private var observer: (any NSObjectProtocol)?

    /// `displays` and `present` exist so that tests can drive `sync()` without real screens or
    /// showing a window. Without `makeContentView` the windows are plain black.
    init(
        displays: @escaping DisplaySource = WallpaperWindowManager.currentDisplays,
        present: @escaping Presenter = { $0.orderFrontRegardless() },
        makeContentView: ContentViewFactory? = nil
    ) {
        self.displays = displays
        self.present = present
        self.makeContentView = makeContentView
    }

    // The observer token is only reachable from the main actor, so it is removed there too.
    isolated deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Matches the windows to the displays now, and again whenever the display set changes.
    func start() {
        sync()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
    }

    /// Creates, closes and re-frames windows until there is exactly one per display, covering it.
    func sync() {
        let current = displays()
        let diff = DisplayDiff(displays: current, windows: windows.mapValues(\.frame))

        for display in diff.close {
            guard let window = windows.removeValue(forKey: display) else { continue }
            window.close()
            Self.logger.info("Closed window for display \(display, privacy: .public)")
        }

        for display in diff.create {
            guard let frame = current[display] else { continue }
            let window = Self.makeWindow(frame: frame)
            if let view = makeContentView?(display) {
                window.contentView = view
            }
            windows[display] = window
            present(window)
            Self.logger.info(
                "Created window for display \(display, privacy: .public), \(Self.size(frame), privacy: .public)"
            )
        }

        for change in diff.reframe {
            guard let window = windows[change.display] else { continue }
            window.setFrame(change.frame, display: true)
            Self.logger.info(
                "Re-framed window for display \(change.display, privacy: .public) to \(Self.size(change.frame), privacy: .public)"
            )
        }

        if !diff.isEmpty {
            onWindowsChanged?()
        }
    }

    /// Builds a wallpaper window covering `frame`, given in global screen coordinates.
    /// It is not put on screen.
    static func makeWindow(frame: CGRect) -> NSWindow {
        // No `screen:` argument: the frame alone places it, in global coordinates.
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        // Behind the desktop icons.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        // The manager owns the window; AppKit releasing it on close would over-release it under ARC.
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        return window
    }

    /// The displays as `NSScreen` reports them. The screens themselves are not kept: their identity
    /// is not stable across display changes, while the display ID is.
    static func currentDisplays() -> [CGDirectDisplayID: CGRect] {
        var result: [CGDirectDisplayID: CGRect] = [:]
        for screen in NSScreen.screens {
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard let number = screen.deviceDescription[key] as? NSNumber else {
                logger.error("Skipped a screen with no display number, \(size(screen.frame), privacy: .public)")
                continue
            }
            result[number.uint32Value] = screen.frame
        }
        return result
    }

    private static func size(_ frame: CGRect) -> String {
        "\(Int(frame.width))x\(Int(frame.height))"
    }
}
