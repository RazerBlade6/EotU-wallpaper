import AppKit
import EyeCore

// Runs before the single-instance check, so it works while the wallpaper is running.
if CommandLine.arguments.dropFirst().contains("--selftest") {
    exit(SelfTest.run())
}

// A developer command: bakes the routes through the stencil's maze into the file given after it.
if let flag = CommandLine.arguments.dropFirst().firstIndex(of: MazeBake.flag) {
    guard flag + 1 < CommandLine.arguments.count else {
        FileHandle.standardError.write(Data("usage: \(MazeBake.flag) <path>\n".utf8))
        exit(2)
    }
    exit(MazeBake.run(to: URL(filePath: CommandLine.arguments[flag + 1])))
}

let logger = AppLog(category: "app")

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
    logger.error("Could not take the instance lock: \(error.localizedDescription)")
    instanceLock = nil
}

let app = NSApplication.shared
// The application's delegate property is weak, so the delegate is kept here.
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
