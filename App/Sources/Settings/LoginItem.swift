import Foundation
import Observation
import ServiceManagement

/// macOS's login-item registration for zclack itself; faked in tests.
@MainActor
protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

@MainActor
struct SystemLoginItem: LoginItemService {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// Open at Login (ADR-018). macOS owns the setting: this only reads and asks to change it.
@MainActor
@Observable
final class LoginItem {
    private(set) var status: SMAppService.Status
    private(set) var error: String?
    /// Only the copy in Applications has to do with the login item. One registered from a build folder
    /// would break at the next build. And macOS moves the login item to whichever copy asks about it,
    /// even if it only reads the state, so any other copy must not ask at all.
    let isInstalled: Bool
    private let service: any LoginItemService
    private let log: ErrorLog

    init(service: (any LoginItemService)? = nil, appURL: URL = Bundle.main.bundleURL, log: ErrorLog = .shared) {
        self.log = log
        let service = service ?? SystemLoginItem()
        self.service = service
        let isInstalled = appURL.deletingLastPathComponent().path(percentEncoded: false)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "Applications"
        self.isInstalled = isInstalled
        status = isInstalled ? service.status : .notRegistered
    }

    /// On, or waiting for the user's approval in System Settings.
    var isOn: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    /// Re-reads the setting: the user can change it in System Settings at any time.
    func refresh() {
        guard isInstalled else { return }
        if status != service.status { status = service.status }
    }

    func set(_ on: Bool) {
        guard isInstalled else { return }
        error = nil
        var thrown: (any Error)?
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            thrown = error
            self.error = "macOS did not change it: \(error.localizedDescription)"
        }
        refresh()
        if needsApproval {
            error = nil // register() throws when approval is needed; that has its own message
        } else if let thrown {
            log.record(thrown, at: .loginItem)
        }
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
