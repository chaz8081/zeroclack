import Foundation
import ServiceManagement
import Testing
@testable import Zclack

@MainActor
private final class FakeLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    /// What registering leads to.
    var afterRegister: SMAppService.Status = .enabled
    var fails = false

    func register() throws {
        if fails { throw CocoaError(.featureUnsupported) }
        status = afterRegister
    }
    func unregister() throws { status = .notRegistered }
}

@MainActor
@Suite struct LoginItemTests {
    private let service = FakeLoginItem()
    private func item(at path: String = "/Applications/Zclack.app") -> LoginItem {
        LoginItem(service: service, appURL: URL(filePath: path))
    }

    @Test func offByDefaultThenOnAndOff() {
        let item = item()
        #expect(!item.isOn)
        item.set(true)
        #expect(item.isOn && !item.needsApproval && item.error == nil)
        item.set(false)
        #expect(!item.isOn)
    }

    @Test func approvalIsReported() {
        service.afterRegister = .requiresApproval
        let item = item()
        item.set(true)
        #expect(item.isOn && item.needsApproval)
    }

    @Test func aRefusalLeavesItOffAndSaysSo() {
        service.fails = true
        let item = item()
        item.set(true)
        #expect(!item.isOn && item.error != nil)
    }

    @Test func followsChangesMadeInSystemSettings() {
        let item = item()
        service.status = .enabled
        item.refresh()
        #expect(item.isOn)
    }

    @Test func onlyAnInstalledCopyCanOpenAtLogin() {
        #expect(item().isInstalled)
        #expect(!item(at: "/Users/me/zeroclack/build/Release/Zclack.app").isInstalled)
    }
}
