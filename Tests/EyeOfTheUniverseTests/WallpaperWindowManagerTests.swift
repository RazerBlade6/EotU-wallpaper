import AppKit
import CoreGraphics
@testable import EyeOfTheUniverse
import Testing

private let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
private let side = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
private let above = CGRect(x: 0, y: 900, width: 2560, height: 1440)

// MARK: - DisplayDiff

@Test func diffCreatesWindowForNewDisplay() {
    let diff = DisplayDiff(displays: [1: main, 2: side], windows: [1: main])
    #expect(diff.create == [2])
    #expect(diff.close.isEmpty)
    #expect(diff.reframe.isEmpty)
}

@Test func diffClosesWindowForRemovedDisplay() {
    let diff = DisplayDiff(displays: [1: main], windows: [1: main, 2: side])
    #expect(diff.create.isEmpty)
    #expect(diff.close == [2])
    #expect(diff.reframe.isEmpty)
}

@Test func diffReframesResizedDisplay() {
    let resized = CGRect(x: 0, y: 0, width: 1280, height: 800)
    let diff = DisplayDiff(displays: [1: resized], windows: [1: main])
    #expect(diff.create.isEmpty)
    #expect(diff.close.isEmpty)
    #expect(diff.reframe == [DisplayDiff.Reframe(display: 1, frame: resized)])
}

@Test func diffReframesRearrangedDisplays() {
    let movedMain = CGRect(x: 1920, y: 0, width: 1440, height: 900)
    let movedSide = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let diff = DisplayDiff(displays: [1: movedMain, 2: movedSide], windows: [1: main, 2: side])
    #expect(diff.create.isEmpty)
    #expect(diff.close.isEmpty)
    #expect(diff.reframe == [
        DisplayDiff.Reframe(display: 1, frame: movedMain),
        DisplayDiff.Reframe(display: 2, frame: movedSide),
    ])
}

@Test func diffIsEmptyWhenNothingChanged() {
    let diff = DisplayDiff(displays: [1: main, 2: side], windows: [1: main, 2: side])
    #expect(diff.isEmpty)
    #expect(DisplayDiff(displays: [:], windows: [:]).isEmpty)
}

@Test func diffHandlesCreateCloseAndReframeTogether() {
    let resized = CGRect(x: 0, y: 0, width: 1280, height: 800)
    let diff = DisplayDiff(
        displays: [1: resized, 3: above, 5: side, 4: main],
        windows: [1: main, 2: side, 4: main, 6: above]
    )
    #expect(diff.create == [3, 5])
    #expect(diff.close == [2, 6])
    #expect(diff.reframe == [DisplayDiff.Reframe(display: 1, frame: resized)])
    #expect(!diff.isEmpty)
}

// MARK: - makeWindow

@MainActor
@Test func makeWindowBuildsDesktopWindow() {
    let frame = CGRect(x: -1920, y: 120, width: 1920, height: 1080)
    let window = WallpaperWindowManager.makeWindow(frame: frame)
    defer { window.close() }

    #expect(window.frame == frame)
    #expect(window.styleMask == .borderless)
    #expect(window.backingType == .buffered)
    #expect(window.level == NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow))))
    #expect(window.collectionBehavior == [.canJoinAllSpaces, .stationary, .ignoresCycle])
    #expect(window.ignoresMouseEvents)
    #expect(window.isOpaque)
    #expect(window.backgroundColor == .black)
    #expect(!window.hasShadow)
    #expect(!window.isReleasedWhenClosed)
    #expect(window.animationBehavior == .none)
    #expect(!window.isRestorable)
    #expect(window.isExcludedFromWindowsMenu)
    #expect(!window.isVisible)
}

// MARK: - sync()

/// Drives a manager with a display list the test controls, and records presentations
/// instead of putting windows on screen.
@MainActor
private final class Harness {
    var displays: [CGDirectDisplayID: CGRect]
    private(set) var presented: [NSWindow] = []
    private(set) var manager: WallpaperWindowManager!

    init(displays: [CGDirectDisplayID: CGRect]) {
        self.displays = displays
        manager = WallpaperWindowManager(
            displays: { [unowned self] in self.displays },
            present: { [unowned self] in self.presented.append($0) }
        )
    }

    var frames: [CGDirectDisplayID: CGRect] {
        manager.windows.mapValues(\.frame)
    }

    func closeAll() {
        for window in manager.windows.values { window.close() }
    }
}

/// The windows that announced they were closing, in order.
@MainActor
private final class CloseRecorder {
    var windows: [ObjectIdentifier] = []
}

@MainActor
@Test func syncCreatesAndPresentsOneWindowPerNewDisplay() throws {
    let harness = Harness(displays: [1: main])
    defer { harness.closeAll() }
    harness.manager.sync()
    #expect(harness.presented.count == 1)

    harness.displays[2] = side
    harness.manager.sync()

    #expect(harness.presented.count == 2)
    let added = try #require(harness.manager.windows[2])
    #expect(harness.presented.last === added)
    #expect(harness.frames == [1: main, 2: side])
    #expect(harness.presented.allSatisfy { !$0.isVisible })
}

@MainActor
@Test func syncClosesAndDropsWindowForRemovedDisplay() throws {
    let harness = Harness(displays: [1: main, 2: side])
    defer { harness.closeAll() }
    harness.manager.sync()
    let removed = try #require(harness.manager.windows[2])
    let kept = try #require(harness.manager.windows[1])

    // close() posts this synchronously on the main thread, so the block runs on the main actor.
    let closed = CloseRecorder()
    let token = NotificationCenter.default.addObserver(
        forName: NSWindow.willCloseNotification, object: nil, queue: nil
    ) { note in
        let window = ObjectIdentifier(note.object as AnyObject)
        MainActor.assumeIsolated { closed.windows.append(window) }
    }
    defer { NotificationCenter.default.removeObserver(token) }

    harness.displays[2] = nil
    harness.manager.sync()

    #expect(harness.manager.windows.count == 1)
    #expect(harness.manager.windows[1] === kept)
    #expect(harness.manager.windows[2] == nil)
    #expect(closed.windows == [ObjectIdentifier(removed)])
    #expect(harness.presented.count == 2)
}

@MainActor
@Test func syncReframesResizedDisplayWithoutRecreating() throws {
    let harness = Harness(displays: [1: main])
    defer { harness.closeAll() }
    harness.manager.sync()
    let window = try #require(harness.manager.windows[1])

    let resized = CGRect(x: 0, y: 0, width: 1280, height: 800)
    harness.displays[1] = resized
    harness.manager.sync()

    #expect(harness.manager.windows[1] === window)
    #expect(window.frame == resized)
    #expect(harness.presented.count == 1)
}

@MainActor
@Test func syncCorrectsWindowMovedBehindItsBack() throws {
    let harness = Harness(displays: [1: main, 2: side])
    defer { harness.closeAll() }
    harness.manager.sync()
    let window = try #require(harness.manager.windows[2])

    window.setFrame(CGRect(x: 300, y: 200, width: 800, height: 600), display: false)
    harness.manager.sync()

    #expect(harness.manager.windows[2] === window)
    #expect(window.frame == side)
    #expect(harness.presented.count == 2)
}

@MainActor
@Test func syncWithNothingChangedDoesNothing() throws {
    let harness = Harness(displays: [1: main, 2: side])
    defer { harness.closeAll() }
    harness.manager.sync()
    let before = harness.manager.windows

    harness.manager.sync()

    #expect(harness.presented.count == 2)
    #expect(harness.manager.windows.count == before.count)
    for (display, window) in before {
        #expect(harness.manager.windows[display] === window)
    }
    #expect(harness.frames == [1: main, 2: side])
}

// MARK: - Content views

/// What a content-view factory was asked for and made, and what each window held when presented.
@MainActor
private final class FactoryRecorder {
    var displays: [CGDirectDisplayID: CGRect] = [:]
    var requested: [CGDirectDisplayID] = []
    var made: [CGDirectDisplayID: NSView] = [:]
    var contentAtPresentation: [ObjectIdentifier: NSView] = [:]
    var presentedCount = 0
}

@MainActor
@Test func contentViewFactoryFillsEachNewWindow() throws {
    let recorder = FactoryRecorder()
    recorder.displays = [1: main, 2: side]

    let manager = WallpaperWindowManager(
        displays: { recorder.displays },
        present: { window in
            recorder.presentedCount += 1
            recorder.contentAtPresentation[ObjectIdentifier(window)] = window.contentView
        },
        makeContentView: { display in
            recorder.requested.append(display)
            let view = NSView()
            recorder.made[display] = view
            return view
        }
    )
    defer { for window in manager.windows.values { window.close() } }

    manager.sync()
    #expect(recorder.requested.sorted() == [1, 2])

    // Nothing new: the factory is not asked again.
    manager.sync()
    #expect(recorder.requested.count == 2)

    recorder.displays[3] = above
    manager.sync()
    #expect(recorder.requested.count == 3)
    #expect(recorder.requested.last == 3)

    for (display, window) in manager.windows {
        let view = try #require(recorder.made[display])
        #expect(window.contentView === view)
        // Already in place when the window was put on screen.
        #expect(recorder.contentAtPresentation[ObjectIdentifier(window)] === view)
    }
    #expect(recorder.presentedCount == 3)
}

@MainActor
@Test func noContentViewFactoryKeepsTheDefaultContentView() throws {
    let reference = WallpaperWindowManager.makeWindow(frame: main)
    defer { reference.close() }
    let manager = WallpaperWindowManager(displays: { [1: main] }, present: { _ in })
    defer { for window in manager.windows.values { window.close() } }

    manager.sync()
    let window = try #require(manager.windows[1])
    let content = try #require(window.contentView)
    #expect(type(of: content) == type(of: try #require(reference.contentView)))
    #expect(content.subviews.isEmpty)
}

@MainActor
@Test func factoryReturningNilKeepsTheDefaultContentView() throws {
    let recorder = FactoryRecorder()
    let manager = WallpaperWindowManager(
        displays: { [1: main] },
        present: { _ in },
        makeContentView: { display in
            recorder.requested.append(display)
            return nil
        }
    )
    defer { for window in manager.windows.values { window.close() } }

    manager.sync()
    #expect(recorder.requested == [1])
    let window = try #require(manager.windows[1])
    #expect(window.contentView != nil)
    #expect(!(window.contentView is MetalView))
}

// MARK: - onWindowsChanged

@MainActor
@Test func onWindowsChangedFiresOnlyAfterASyncThatChangesSomething() throws {
    let harness = Harness(displays: [1: main])
    defer { harness.closeAll() }
    var calls = 0
    harness.manager.onWindowsChanged = { calls += 1 }

    harness.manager.sync()
    #expect(calls == 1)

    harness.manager.sync()
    #expect(calls == 1)

    harness.displays[2] = side
    harness.manager.sync()
    #expect(calls == 2)

    harness.displays[1] = CGRect(x: 0, y: 0, width: 1280, height: 800)
    harness.manager.sync()
    #expect(calls == 3)

    harness.displays[2] = nil
    harness.manager.sync()
    #expect(calls == 4)

    harness.manager.sync()
    #expect(calls == 4)
}

@MainActor
@Test func onWindowsChangedSeesTheWindowsAlreadyInPlace() throws {
    let harness = Harness(displays: [1: main, 2: side])
    defer { harness.closeAll() }
    var seen: [[CGDirectDisplayID]] = []
    harness.manager.onWindowsChanged = { [unowned harness] in
        seen.append(harness.manager.windows.keys.sorted())
    }

    harness.manager.sync()
    harness.displays[2] = nil
    harness.manager.sync()
    #expect(seen == [[1, 2], [1]])
}
