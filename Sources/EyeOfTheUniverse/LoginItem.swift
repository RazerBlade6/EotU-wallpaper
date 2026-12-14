import EyeCore
import Foundation
import os
import ServiceManagement

/// The login item's status, as `SMAppService` reports it.
enum LoginItemStatus: Equatable, Sendable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound

    var name: String {
        switch self {
        case .notRegistered: "not registered"
        case .enabled: "enabled"
        case .requiresApproval: "requires approval"
        case .notFound: "not found"
        }
    }

    /// A status added in a later release is taken as `notFound`, which the menu shows as off.
    init(_ status: SMAppService.Status) {
        switch status {
        case .notRegistered: self = .notRegistered
        case .enabled: self = .enabled
        case .requiresApproval: self = .requiresApproval
        case .notFound: self = .notFound
        @unknown default: self = .notFound
        }
    }
}

/// What the login item controller drives: `SMAppService.mainApp` in the app, a fake in tests.
@MainActor
protocol LoginItemService: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    /// Opens the Login Items page of System Settings.
    func openSystemSettings()
}

/// The real login item, over `SMAppService.mainApp`. Built only by the app delegate: registering
/// changes the user's system, so nothing in the tests may construct or call it.
@MainActor
final class MainAppLoginItem: LoginItemService {
    var status: LoginItemStatus { LoginItemStatus(SMAppService.mainApp.status) }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Where the app runs from, and whether it may be a login item from there (PLAN 4.18).
enum AppLocation {
    /// True when `bundlePath` lies inside one of `applicationDirectories`, directly or in a
    /// subfolder, and is not a translocated copy. Both are standardised first; a relative path
    /// is never eligible.
    nonisolated static func isEligible(bundlePath: String, applicationDirectories: [String]) -> Bool {
        guard let bundle = components(of: bundlePath), !bundle.contains("AppTranslocation") else {
            return false
        }
        return applicationDirectories.contains { directory in
            guard let parent = components(of: directory) else { return false }
            return bundle.count > parent.count && Array(bundle.prefix(parent.count)) == parent
        }
    }

    /// The running app, checked against the local and the user Applications folders.
    nonisolated static func currentAppIsEligible() -> Bool {
        let directories = FileManager.default
            .urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
            .map(\.path)
        return isEligible(bundlePath: Bundle.main.bundlePath, applicationDirectories: directories)
    }

    /// The path's components with empty and `.` ones dropped and `..` applied, without looking
    /// at the file system; `nil` for a relative path. `..` at the root stays at the root.
    nonisolated private static func components(of path: String) -> [Substring]? {
        guard path.hasPrefix("/") else { return nil }
        var result: [Substring] = []
        for component in path.split(separator: "/") {
            switch component {
            case ".": continue
            case "..": _ = result.popLast()
            default: result.append(component)
            }
        }
        return result
    }
}

/// The record that the app has registered itself as a login item by default: stored preferences
/// in the app, memory in tests. Once set it is never cleared, so a user who turns Start at Login
/// off is not registered again.
struct FirstLaunchRecord {
    var wasAttempted: @MainActor () -> Bool
    var markAttempted: @MainActor () -> Void

    static let key = "StartAtLoginRegisteredByDefault"

    /// The record kept in `defaults` under `key`.
    @MainActor
    static func stored(in defaults: UserDefaults) -> FirstLaunchRecord {
        FirstLaunchRecord(
            wasAttempted: { defaults.bool(forKey: key) },
            markAttempted: { defaults.set(true, forKey: key) }
        )
    }
}

/// Drives the Start at Login item (PLAN 4.18). The state is read from the service each time it
/// is asked for, since the status can change in System Settings while the app runs. With
/// `--stats` it prints what it did and the status that followed, for check 8.
@MainActor
final class LoginItemController {
    typealias Output = ListeningController.Output

    enum State: Equatable, Sendable {
        /// The app is not in an Applications folder: the toggle is disabled.
        case unavailable
        case off
        case on
        /// Registered, but waiting for the user to allow it in System Settings.
        case needsApproval
    }

    /// The `--stats` lines. `status` is always the one read after the action.
    enum StatsEvent: Equatable {
        case launch(status: LoginItemStatus, isEligible: Bool)
        case registered(status: LoginItemStatus)
        case registeredAtFirstLaunch(status: LoginItemStatus)
        case registerAtFirstLaunchFailed(error: String, status: LoginItemStatus)
        case unregistered(status: LoginItemStatus)
        case openedSystemSettings(status: LoginItemStatus)
        case registerFailed(error: String, status: LoginItemStatus)
        case unregisterFailed(error: String, status: LoginItemStatus)
    }

    private static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "login")

    private let service: any LoginItemService
    private let isEligibleLocation: Bool
    private let printsStats: Bool
    private let output: Output

    init(
        service: any LoginItemService,
        isEligibleLocation: Bool,
        printsStats: Bool,
        output: @escaping Output = ListeningController.writeToStandardOutput
    ) {
        self.service = service
        self.isEligibleLocation = isEligibleLocation
        self.printsStats = printsStats
        self.output = output
    }

    var state: State {
        guard isEligibleLocation else { return .unavailable }
        switch service.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        case .notRegistered, .notFound: return .off
        }
    }

    /// Turns the login item on or off, or, while it waits for approval, opens System Settings
    /// where it is approved. Does nothing outside the Applications folder. A failure is logged
    /// and printed, never thrown.
    func toggle() {
        switch state {
        case .unavailable:
            return
        case .on:
            do {
                try service.unregister()
                emit(.unregistered(status: service.status))
            } catch {
                let description = Self.describe(error)
                Self.logger.error("Unregister failed: \(description, privacy: .public)")
                emit(.unregisterFailed(error: description, status: service.status))
            }
        case .off:
            do {
                try service.register()
                emit(.registered(status: service.status))
            } catch {
                let description = Self.describe(error)
                Self.logger.error("Register failed: \(description, privacy: .public)")
                emit(.registerFailed(error: description, status: service.status))
            }
        case .needsApproval:
            service.openSystemSettings()
            emit(.openedSystemSettings(status: service.status))
        }
    }

    /// Starting at login is the default (I12): the first time the app is launched from an
    /// Applications folder it registers itself, once. `record` remembers that, so turning the item
    /// off afterwards is respected, and so is a failure: it is not retried at every launch.
    /// Outside the Applications folder nothing is done and nothing is remembered, so the first
    /// launch from there still registers. An item that is already on, or waiting for approval, is
    /// left as it is and remembered. A failure is logged and printed, never thrown.
    func registerAtFirstLaunch(record: FirstLaunchRecord) {
        guard !record.wasAttempted() else { return }
        switch state {
        case .unavailable:
            return
        case .on, .needsApproval:
            record.markAttempted()
        case .off:
            // Remembered before the attempt, so a launch that dies here does not try again.
            record.markAttempted()
            do {
                try service.register()
                let status = service.status
                Self.logger.notice("First launch: registered, status \(status.name, privacy: .public)")
                emit(.registeredAtFirstLaunch(status: status))
            } catch {
                let description = Self.describe(error)
                Self.logger.error("First launch: register failed: \(description, privacy: .public)")
                emit(.registerAtFirstLaunchFailed(error: description, status: service.status))
            }
        }
    }

    /// Records the status and the location once at launch, as a notice so it is kept on disk and
    /// a trial run from the Applications folder, with no terminal, can read it with `log show`.
    func reportLaunch() {
        let status = service.status
        let location = Self.locationName(isEligibleLocation)
        Self.logger.notice(
            "Launch: start at login status \(status.name, privacy: .public), location \(location, privacy: .public)"
        )
        emit(.launch(status: status, isEligible: isEligibleLocation))
    }

    // MARK: - Stats lines

    private func emit(_ event: StatsEvent) {
        guard printsStats else { return }
        output(Self.statsLine(event))
    }

    nonisolated static func statsLine(_ event: StatsEvent) -> String {
        switch event {
        case let .launch(status, isEligible):
            return "login item: status \(status.name), location \(locationName(isEligible))"
        case let .registered(status):
            return "login item: registered, status \(status.name)"
        case let .registeredAtFirstLaunch(status):
            return "login item: first launch, registered, status \(status.name)"
        case let .registerAtFirstLaunchFailed(error, status):
            return "login item: first launch, register failed: \(error), status \(status.name)"
        case let .unregistered(status):
            return "login item: unregistered, status \(status.name)"
        case let .openedSystemSettings(status):
            return "login item: opened System Settings, status \(status.name)"
        case let .registerFailed(error, status):
            return "login item: register failed: \(error), status \(status.name)"
        case let .unregisterFailed(error, status):
            return "login item: unregister failed: \(error), status \(status.name)"
        }
    }

    /// The error's description, followed by its domain and code, which say more in a trial than
    /// the description alone.
    nonisolated static func describe(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.localizedDescription) (\(error.domain) \(error.code))"
    }

    nonisolated private static func locationName(_ isEligible: Bool) -> String {
        isEligible ? "eligible" : "not eligible"
    }
}
