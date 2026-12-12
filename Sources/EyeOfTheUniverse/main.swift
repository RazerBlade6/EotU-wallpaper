import AppKit
import EyeCore
import os

// Runs before the single-instance check, so it works while the wallpaper is running.
if CommandLine.arguments.dropFirst().contains("--selftest") {
    exit(SelfTest.run())
}

let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "app")

// Taken before any NSApplication exists, and kept for the whole process.
let instanceLock: InstanceLock?
do {
    guard let lock = try InstanceLock(at: InstanceLock.defaultURL) else {
        logger.notice("Another instance is already running; exiting.")
        FileHandle.standardError.write(Data("\(AppIdentity.name) is already running.\n".utf8))
        // A second launch is not an error.
        exit(0)
    }
    instanceLock = lock
} catch {
    // Running without the guard is preferred to not running.
    logger.error("Could not take the instance lock: \(error.localizedDescription, privacy: .public)")
    instanceLock = nil
}

let app = NSApplication.shared
// The application's delegate property is weak, so the delegate is kept here.
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
