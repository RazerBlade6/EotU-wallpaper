@testable import EyeOfTheUniverse
import Foundation
import ServiceManagement
import Testing

// Everything here runs against a fake service: the real `SMAppService` is never registered,
// unregistered or even constructed, since that would change the system's login items.

/// A login item that records every call and can be told to fail.
@MainActor
final class FakeLoginItemService: LoginItemService {
    var status: LoginItemStatus
    /// Every call, in order: "register", "unregister", "openSystemSettings".
    var calls: [String] = []
    var registerError: (any Error)?
    var unregisterError: (any Error)?
    /// The status a successful register leaves behind.
    var statusAfterRegister: LoginItemStatus = .enabled

    init(status: LoginItemStatus = .notRegistered) {
        self.status = status
    }

    func register() throws {
        calls.append("register")
        if let registerError { throw registerError }
        status = statusAfterRegister
    }

    func unregister() throws {
        calls.append("unregister")
        if let unregisterError { throw unregisterError }
        status = .notRegistered
    }

    func openSystemSettings() {
        calls.append("openSystemSettings")
    }
}

/// An error whose description, domain and code the expected lines can spell out.
private let operationNotPermitted = NSError(
    domain: "SMAppServiceErrorDomain",
    code: 1,
    userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"]
)

@MainActor
private final class Harness {
    let service: FakeLoginItemService
    var lines: [String] = []
    private(set) var controller: LoginItemController!

    init(status: LoginItemStatus = .notRegistered, isEligibleLocation: Bool = true, printsStats: Bool = true) {
        service = FakeLoginItemService(status: status)
        controller = LoginItemController(
            service: service,
            isEligibleLocation: isEligibleLocation,
            printsStats: printsStats,
            output: { [unowned self] in self.lines.append($0) }
        )
    }
}

// MARK: - Status

@Test func loginItemStatusNames() {
    #expect(LoginItemStatus.notRegistered.name == "not registered")
    #expect(LoginItemStatus.enabled.name == "enabled")
    #expect(LoginItemStatus.requiresApproval.name == "requires approval")
    #expect(LoginItemStatus.notFound.name == "not found")
}

/// Only builds `SMAppService.Status` values; no service is asked for anything.
@Test func loginItemStatusFromServiceManagement() throws {
    #expect(LoginItemStatus(.notRegistered) == .notRegistered)
    #expect(LoginItemStatus(.enabled) == .enabled)
    #expect(LoginItemStatus(.requiresApproval) == .requiresApproval)
    #expect(LoginItemStatus(.notFound) == .notFound)
    let future = try #require(SMAppService.Status(rawValue: 99))
    #expect(LoginItemStatus(future) == .notFound)
}

// MARK: - Location

private let applicationDirectories = ["/Applications", "/Users/someone/Applications"]

private func isEligible(_ path: String) -> Bool {
    AppLocation.isEligible(bundlePath: path, applicationDirectories: applicationDirectories)
}

@Test func appsInAnApplicationsFolderAreEligible() {
    #expect(isEligible("/Applications/Eye of the Universe.app"))
    #expect(isEligible("/Applications/Utilities/Eye of the Universe.app"))
    #expect(isEligible("/Users/someone/Applications/Eye of the Universe.app"))
}

@Test func appsElsewhereAreNotEligible() {
    #expect(!isEligible("/Users/someone/Development/EotU-wallpaper/build/Eye of the Universe.app"))
    #expect(!isEligible("/Users/someone/Desktop/Eye of the Universe.app"))
    #expect(!isEligible(
        "/private/var/folders/xy/abc/T/AppTranslocation/1234-5678/d/Eye of the Universe.app"
    ))
    #expect(!isEligible("/ApplicationsOther/Eye of the Universe.app"))
    #expect(!isEligible("/Applications"))
    #expect(!isEligible("/Applications/"))
    #expect(!isEligible("Applications/Eye of the Universe.app"))
    #expect(!isEligible("/Users/other/Applications/Eye of the Universe.app"))
}

@Test func aTranslocatedCopyInsideApplicationsIsNotEligible() {
    #expect(!isEligible("/Applications/AppTranslocation/1234/d/Eye of the Universe.app"))
}

@Test func pathsAreStandardisedBeforeTheyAreCompared() {
    #expect(isEligible("/Applications/Eye of the Universe.app/"))
    #expect(isEligible("/Applications//./Eye of the Universe.app"))
    #expect(isEligible("/Users/someone/Desktop/../Applications/Eye of the Universe.app"))
    #expect(!isEligible("/Applications/../Users/someone/Desktop/Eye of the Universe.app"))
    #expect(!isEligible("/Applications/Utilities/../../Eye of the Universe.app"))
    #expect(AppLocation.isEligible(
        bundlePath: "/Applications/Eye of the Universe.app",
        applicationDirectories: ["/Applications/"]
    ))
    #expect(AppLocation.isEligible(
        bundlePath: "/Users/someone/Applications/Eye of the Universe.app",
        applicationDirectories: ["/Users/someone/Desktop/../Applications"]
    ))
    #expect(!AppLocation.isEligible(bundlePath: "/Applications/Eye of the Universe.app", applicationDirectories: []))
}

// MARK: - State

@MainActor
@Test func stateFollowsTheServiceStatus() {
    let harness = Harness()
    harness.service.status = .notRegistered
    #expect(harness.controller.state == .off)
    harness.service.status = .notFound
    #expect(harness.controller.state == .off)
    harness.service.status = .enabled
    #expect(harness.controller.state == .on)
    harness.service.status = .requiresApproval
    #expect(harness.controller.state == .needsApproval)
}

@MainActor
@Test func stateIsUnavailableOutsideTheApplicationsFolder() {
    let harness = Harness(isEligibleLocation: false)
    for status in [LoginItemStatus.notRegistered, .enabled, .requiresApproval, .notFound] {
        harness.service.status = status
        #expect(harness.controller.state == .unavailable)
    }
}

// MARK: - Toggle

@MainActor
@Test func toggleRegistersWhenOff() {
    let harness = Harness(status: .notRegistered)
    harness.controller.toggle()
    #expect(harness.service.calls == ["register"])
    #expect(harness.controller.state == .on)
    #expect(harness.lines == ["login item: registered, status enabled"])
}

@MainActor
@Test func toggleRegistersWhenNotFound() {
    let harness = Harness(status: .notFound)
    harness.controller.toggle()
    #expect(harness.service.calls == ["register"])
    #expect(harness.lines == ["login item: registered, status enabled"])
}

@MainActor
@Test func aRegisterThatNeedsApprovalIsReported() {
    let harness = Harness(status: .notRegistered)
    harness.service.statusAfterRegister = .requiresApproval
    harness.controller.toggle()
    #expect(harness.service.calls == ["register"])
    #expect(harness.controller.state == .needsApproval)
    #expect(harness.lines == ["login item: registered, status requires approval"])
}

@MainActor
@Test func toggleUnregistersWhenOn() {
    let harness = Harness(status: .enabled)
    harness.controller.toggle()
    #expect(harness.service.calls == ["unregister"])
    #expect(harness.controller.state == .off)
    #expect(harness.lines == ["login item: unregistered, status not registered"])
}

@MainActor
@Test func toggleOpensSystemSettingsWhileApprovalIsNeeded() {
    let harness = Harness(status: .requiresApproval)
    harness.controller.toggle()
    #expect(harness.service.calls == ["openSystemSettings"])
    #expect(harness.controller.state == .needsApproval)
    #expect(harness.lines == ["login item: opened System Settings, status requires approval"])
}

@MainActor
@Test func toggleDoesNothingOutsideTheApplicationsFolder() {
    for status in [LoginItemStatus.notRegistered, .enabled, .requiresApproval, .notFound] {
        let harness = Harness(status: status, isEligibleLocation: false)
        harness.controller.toggle()
        #expect(harness.service.calls.isEmpty)
        #expect(harness.service.status == status)
        #expect(harness.lines.isEmpty)
    }
}

@MainActor
@Test func aFailedRegisterIsSurvivedAndReported() {
    let harness = Harness(status: .notRegistered)
    harness.service.registerError = operationNotPermitted
    harness.controller.toggle()
    #expect(harness.service.calls == ["register"])
    #expect(harness.controller.state == .off)
    #expect(harness.lines == [
        "login item: register failed: Operation not permitted (SMAppServiceErrorDomain 1), status not registered",
    ])

    // The next click tries again.
    harness.service.registerError = nil
    harness.controller.toggle()
    #expect(harness.service.calls == ["register", "register"])
    #expect(harness.controller.state == .on)
}

// MARK: - Registering by default at first launch

/// A first-launch record kept in memory.
@MainActor
private final class MemoryRecord {
    var attempted: Bool
    var marks = 0

    init(attempted: Bool = false) {
        self.attempted = attempted
    }

    var record: FirstLaunchRecord {
        FirstLaunchRecord(
            wasAttempted: { [unowned self] in self.attempted },
            markAttempted: { [unowned self] in
                self.attempted = true
                self.marks += 1
            }
        )
    }
}

@MainActor
@Test func theFirstLaunchFromApplicationsRegistersOnce() {
    for status in [LoginItemStatus.notRegistered, .notFound] {
        let harness = Harness(status: status)
        let memory = MemoryRecord()
        harness.controller.registerAtFirstLaunch(record: memory.record)
        #expect(harness.service.calls == ["register"])
        #expect(harness.controller.state == .on)
        #expect(memory.attempted)
        #expect(harness.lines == ["login item: first launch, registered, status enabled"])

        // The next launch does nothing, and nor does one after the user has turned it off.
        harness.controller.registerAtFirstLaunch(record: memory.record)
        harness.controller.toggle()
        #expect(harness.controller.state == .off)
        harness.controller.registerAtFirstLaunch(record: memory.record)
        #expect(harness.service.calls == ["register", "unregister"])
        #expect(harness.controller.state == .off)
        #expect(memory.marks == 1)
    }
}

@MainActor
@Test func aLaunchOutsideApplicationsRegistersNothingAndRemembersNothing() {
    let memory = MemoryRecord()
    let outside = Harness(isEligibleLocation: false)
    outside.controller.registerAtFirstLaunch(record: memory.record)
    #expect(outside.service.calls.isEmpty)
    #expect(!memory.attempted)
    #expect(outside.lines.isEmpty)

    // Moved to Applications: its first launch from there registers.
    let inside = Harness()
    inside.controller.registerAtFirstLaunch(record: memory.record)
    #expect(inside.service.calls == ["register"])
    #expect(memory.attempted)
}

@MainActor
@Test func anItemAlreadyOnOrWaitingIsLeftAloneAndRemembered() {
    for status in [LoginItemStatus.enabled, .requiresApproval] {
        let harness = Harness(status: status)
        let memory = MemoryRecord()
        harness.controller.registerAtFirstLaunch(record: memory.record)
        #expect(harness.service.calls.isEmpty)
        #expect(harness.service.status == status)
        #expect(memory.attempted)
        #expect(harness.lines.isEmpty)
    }
}

@MainActor
@Test func aFirstLaunchRegisterThatNeedsApprovalIsReported() {
    let harness = Harness()
    harness.service.statusAfterRegister = .requiresApproval
    let memory = MemoryRecord()
    harness.controller.registerAtFirstLaunch(record: memory.record)
    #expect(harness.controller.state == .needsApproval)
    #expect(harness.lines == ["login item: first launch, registered, status requires approval"])
}

@MainActor
@Test func aFailedFirstLaunchRegisterIsSurvivedReportedAndNotRetried() {
    let harness = Harness()
    harness.service.registerError = operationNotPermitted
    let memory = MemoryRecord()
    harness.controller.registerAtFirstLaunch(record: memory.record)
    #expect(harness.service.calls == ["register"])
    #expect(harness.controller.state == .off)
    #expect(memory.attempted)
    #expect(harness.lines == [
        "login item: first launch, register failed: Operation not permitted (SMAppServiceErrorDomain 1), "
            + "status not registered",
    ])

    // Not tried again at the next launch; the menu item still works.
    harness.service.registerError = nil
    harness.controller.registerAtFirstLaunch(record: memory.record)
    #expect(harness.service.calls == ["register"])
    harness.controller.toggle()
    #expect(harness.controller.state == .on)
}

@MainActor
@Test func theStoredRecordIsOneKeyInTheGivenDefaults() throws {
    #expect(FirstLaunchRecord.key == "StartAtLoginRegisteredByDefault")
    // A suite of its own, removed afterwards: the app's preferences are not touched.
    let suite = "local.eotu.wallpaper.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let record = FirstLaunchRecord.stored(in: defaults)
    #expect(!record.wasAttempted())
    record.markAttempted()
    #expect(record.wasAttempted())
    #expect(defaults.bool(forKey: "StartAtLoginRegisteredByDefault"))
    #expect(FirstLaunchRecord.stored(in: defaults).wasAttempted())
}

@MainActor
@Test func aFailedUnregisterIsSurvivedAndReported() {
    let harness = Harness(status: .enabled)
    harness.service.unregisterError = operationNotPermitted
    harness.controller.toggle()
    #expect(harness.service.calls == ["unregister"])
    #expect(harness.controller.state == .on)
    #expect(harness.lines == [
        "login item: unregister failed: Operation not permitted (SMAppServiceErrorDomain 1), status enabled",
    ])
}

// MARK: - Launch report and stats lines

@MainActor
@Test func reportLaunchPrintsTheStatusAndLocation() {
    let eligible = Harness(status: .notRegistered)
    eligible.controller.reportLaunch()
    #expect(eligible.lines == ["login item: status not registered, location eligible"])
    #expect(eligible.service.calls.isEmpty)

    let elsewhere = Harness(status: .notRegistered, isEligibleLocation: false)
    elsewhere.controller.reportLaunch()
    #expect(elsewhere.lines == ["login item: status not registered, location not eligible"])
    #expect(elsewhere.service.calls.isEmpty)
}

@MainActor
@Test func nothingIsPrintedWithoutStats() {
    let harness = Harness(status: .notRegistered, printsStats: false)
    harness.controller.reportLaunch()
    harness.controller.toggle()
    harness.controller.toggle()
    harness.service.status = .requiresApproval
    harness.controller.toggle()
    harness.service.status = .notRegistered
    harness.service.registerError = operationNotPermitted
    harness.controller.toggle()
    harness.service.status = .enabled
    harness.service.unregisterError = operationNotPermitted
    harness.controller.toggle()
    #expect(harness.service.calls == ["register", "unregister", "openSystemSettings", "register", "unregister"])
    #expect(harness.lines.isEmpty)
}

@Test func loginItemStatsLines() {
    typealias Event = LoginItemController.StatsEvent
    #expect(LoginItemController.statsLine(.launch(status: .notRegistered, isEligible: true))
        == "login item: status not registered, location eligible")
    #expect(LoginItemController.statsLine(.launch(status: .notRegistered, isEligible: false))
        == "login item: status not registered, location not eligible")
    #expect(LoginItemController.statsLine(.launch(status: .notFound, isEligible: true))
        == "login item: status not found, location eligible")
    #expect(LoginItemController.statsLine(.registered(status: .enabled))
        == "login item: registered, status enabled")
    #expect(LoginItemController.statsLine(.registeredAtFirstLaunch(status: .enabled))
        == "login item: first launch, registered, status enabled")
    #expect(LoginItemController.statsLine(
        Event.registerAtFirstLaunchFailed(error: "Operation not permitted", status: .notFound)
    ) == "login item: first launch, register failed: Operation not permitted, status not found")
    #expect(LoginItemController.statsLine(.unregistered(status: .notRegistered))
        == "login item: unregistered, status not registered")
    #expect(LoginItemController.statsLine(.openedSystemSettings(status: .requiresApproval))
        == "login item: opened System Settings, status requires approval")
    #expect(LoginItemController.statsLine(Event.registerFailed(error: "Operation not permitted", status: .notRegistered))
        == "login item: register failed: Operation not permitted, status not registered")
    #expect(LoginItemController.statsLine(Event.unregisterFailed(error: "Operation not permitted", status: .enabled))
        == "login item: unregister failed: Operation not permitted, status enabled")
}

@Test func errorDescriptionsCarryTheDomainAndCode() {
    #expect(LoginItemController.describe(operationNotPermitted)
        == "Operation not permitted (SMAppServiceErrorDomain 1)")
}
