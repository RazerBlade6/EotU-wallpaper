import EyeCore
import Foundation
import os
import Synchronization

/// The app's last few log lines, kept in memory so Copy Diagnostics can end with them. Reading
/// them back from the system log was tried and rejected: it is slow, and does not always return
/// what was just written.
///
/// A ring of the last `capacity` entries, the oldest dropped first. Written from any thread through
/// a lock, so it is never written from the audio IO thread, which logs nothing.
final class RecentLog: Sendable {
    /// How important a line is: the levels the app logs at.
    enum Level: Sendable, Equatable {
        case info
        case notice
        case error
    }

    struct Entry: Sendable, Equatable {
        var date: Date
        var category: String
        var level: Level
        var message: String
    }

    /// The number of entries the app's log keeps.
    static let defaultCapacity = 20

    /// The one every `AppLog` writes to unless it is given another.
    static let shared = RecentLog()

    let capacity: Int

    /// The entries in the order they arrived; never more than `capacity`.
    private let storage = Mutex<[Entry]>([])

    init(capacity: Int = RecentLog.defaultCapacity) {
        self.capacity = max(capacity, 1)
    }

    func add(_ entry: Entry) {
        let capacity = capacity
        storage.withLock { entries in
            entries.append(entry)
            if entries.count > capacity {
                entries.removeFirst(entries.count - capacity)
            }
        }
    }

    /// The entries kept, oldest first.
    var entries: [Entry] {
        storage.withLock { $0 }
    }
}

/// Logs a line to the system log and keeps it in a `RecentLog`, so the diagnostics can show it.
/// Every log line the app writes goes through one of these.
///
/// The whole message reaches the system log public, as each call site's interpolations always
/// were: the messages carry nothing private.
struct AppLog: Sendable {
    let category: String
    private let logger: Logger
    private let recent: RecentLog
    private let clock: @Sendable () -> Date

    /// `recent` and `clock` are for tests; the app keeps the defaults.
    init(category: String, recent: RecentLog = .shared, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.category = category
        logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: category)
        self.recent = recent
        self.clock = clock
    }

    func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
        keep(message, .info)
    }

    func notice(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        keep(message, .notice)
    }

    func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        keep(message, .error)
    }

    private func keep(_ message: String, _ level: RecentLog.Level) {
        recent.add(RecentLog.Entry(date: clock(), category: category, level: level, message: message))
    }
}
