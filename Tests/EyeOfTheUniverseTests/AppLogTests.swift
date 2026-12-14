@testable import EyeOfTheUniverse
import Foundation
import Testing

private let noon = Date(timeIntervalSince1970: 1_800_000_000)

private func entry(_ message: String) -> RecentLog.Entry {
    RecentLog.Entry(date: noon, category: "test", level: .notice, message: message)
}

@Test func theAppsRecentLogKeepsTwentyLines() {
    #expect(RecentLog.defaultCapacity == 20)
    #expect(RecentLog().capacity == 20)
    #expect(RecentLog.shared.capacity == 20)
}

@Test func aRecentLogKeepsItsEntriesOldestFirst() {
    let log = RecentLog()
    #expect(log.entries.isEmpty)
    log.add(entry("one"))
    log.add(entry("two"))
    log.add(entry("three"))
    #expect(log.entries.map(\.message) == ["one", "two", "three"])
}

@Test func aFullRecentLogDropsTheOldestFirst() {
    let log = RecentLog()
    for index in 1...25 {
        log.add(entry("line \(index)"))
    }
    #expect(log.entries.count == 20)
    #expect(log.entries.map(\.message) == (6...25).map { "line \($0)" })
}

@Test func concurrentWritesLoseNothingBeyondTheCapacity() {
    let threads = 8
    let perThread = 200

    // Room for everything: every line arrives, each thread's in its own order.
    let roomy = RecentLog(capacity: threads * perThread)
    DispatchQueue.concurrentPerform(iterations: threads) { thread in
        for index in 0..<perThread {
            roomy.add(entry("\(thread) \(index)"))
        }
    }
    let entries = roomy.entries
    #expect(entries.count == threads * perThread)
    #expect(Set(entries.map(\.message)).count == threads * perThread)
    for thread in 0..<threads {
        let own = entries.map(\.message).filter { $0.hasPrefix("\(thread) ") }
        #expect(own == (0..<perThread).map { "\(thread) \($0)" })
    }

    // The app's size: exactly twenty are left, each one a line that was written.
    let small = RecentLog()
    DispatchQueue.concurrentPerform(iterations: threads) { thread in
        for index in 0..<perThread {
            small.add(entry("\(thread) \(index)"))
        }
    }
    #expect(small.entries.count == 20)
    #expect(small.entries.allSatisfy { $0.message.split(separator: " ").count == 2 })
}

@Test func anAppLogKeepsEachLineWithItsCategoryAndLevel() {
    let recent = RecentLog()
    let log = AppLog(category: "diagnostics-test", recent: recent, clock: { noon })
    #expect(log.category == "diagnostics-test")
    log.info("An info line")
    log.notice("A notice: 3 callbacks/s")
    log.error("An error")
    #expect(recent.entries == [
        RecentLog.Entry(date: noon, category: "diagnostics-test", level: .info, message: "An info line"),
        RecentLog.Entry(date: noon, category: "diagnostics-test", level: .notice, message: "A notice: 3 callbacks/s"),
        RecentLog.Entry(date: noon, category: "diagnostics-test", level: .error, message: "An error"),
    ])
}
