import Foundation
import ServiceManagement
import Speech
import Testing
import ZclackCore
@testable import Zclack

private struct Broken: Error {}

private struct BrokenSpeechEngine: SpeechModelEngine {
    let installed: Bool
    func assetStatus() async -> AssetInventory.Status { installed ? .installed : .supported }
    func prepare() async throws { throw Broken() }
    func installAssets() async throws { throw Broken() }
    func reserveAssets() async throws { throw Broken() }
}

@MainActor
private final class RefusingLoginItem: LoginItemService {
    var status: SMAppService.Status
    let afterRefusal: SMAppService.Status
    init(afterRefusal: SMAppService.Status) {
        status = .notRegistered
        self.afterRefusal = afterRefusal
    }
    func register() throws {
        status = afterRefusal
        throw NSError(domain: "SMAppServiceErrorDomain", code: 1)
    }
    func unregister() throws {}
}

@MainActor
@Suite struct ErrorLogWiringTests {
    private let log = ErrorLog(write: { _ in })

    private var places: [LogPlace] {
        log.entries.compactMap { if case .failed(let place, _) = $0.event { place } else { nil } }
    }

    @Test func speechModelDownloadAndLoadingFailures() async {
        await EngineHub(speechEngine: BrokenSpeechEngine(installed: false), log: log).downloadSpeechModel()
        await EngineHub(speechEngine: BrokenSpeechEngine(installed: true), log: log).prepareSpeechModel()
        #expect(places == [.speechModelDownload, .speechModelReservation, .speechModelLoad])
    }

    @Test func refinementFailure() async {
        await EngineHub(modelRoot: URL(filePath: "/nonexistent"), log: log).prepareRefinement()
        #expect(places == [.refinement])
    }

    @Test func aHotkeyThatCannotBeRegistered() {
        let first = HotkeyCenter(log: log), second = HotkeyCenter(log: log)
        defer {
            first.invalidate()
            second.invalidate()
        }
        // ⌃⌥⇧⌘F19: nothing else uses it. Registering it twice fails the second time.
        let shortcut = HotkeyCenter.Shortcut(keyCode: 80, modifiers: 0x1B00)
        try? first.register(shortcut)
        #expect(throws: (any Error).self) { try second.register(shortcut) }
        #expect(places == [.hotkey])
        #expect(log.entries.first?.event.line.contains("domain NSOSStatusErrorDomain, code -9878") == true)
    }

    @Test func aMissingModelList() {
        _ = ModelLibrary(manifest: .failure(.init(reason: "/Users/alex")), bundleRoot: URL(filePath: "/nonexistent"),
                         storeRoot: URL(filePath: "/nonexistent"), log: log)
        #expect(places == [.modelCheck])
    }

    @Test func aRefusedLoginItemButNotOneWaitingForApproval() {
        let applications = URL(filePath: "/Applications/Zclack.app")
        LoginItem(service: RefusingLoginItem(afterRefusal: .requiresApproval), appURL: applications, log: log)
            .set(true)
        #expect(places.isEmpty)
        LoginItem(service: RefusingLoginItem(afterRefusal: .notRegistered), appURL: applications, log: log).set(true)
        #expect(places == [.loginItem])
    }
}
