import Foundation
import Testing
@testable import Zclack

/// Recordings are deleted after 30 days, and only recordings (ADR-030). Every date is passed in.
@MainActor
@Suite final class HistoryExpiryTests {
    private let suiteName = "dev.zclack.tests.expiry.\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suiteName)!
    private let root = FileManager.default.temporaryDirectory.appending(path: "zclack-expiry-\(UUID().uuidString)")
    private var folder: URL { root.appending(path: "History.noindex") }
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeStore() -> HistoryStore {
        let store = HistoryStore(defaults: defaults, folder: folder)
        store.setEnabled(true)
        store.setSavesAudio(true)
        return store
    }

    @discardableResult
    private func save(_ text: String, on date: Date, to store: HistoryStore, cut: Bool = false) -> Bool {
        store.record(
            .init(text: text, outcome: .pasted, duration: 1, refined: true, aiCleanup: false, date: date,
                  audioCut: cut),
            audio: [0.1], now: date)
    }

    private func audioFiles() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Audio").path).count) ?? 0
    }

    @Test func theSwitchIsOnByDefaultAndRemembered() {
        let store = makeStore()
        #expect(store.recordingsExpire)
        store.setRecordingsExpire(false)
        #expect(!HistoryStore(defaults: defaults, folder: folder).recordingsExpire)
    }

    @Test func aRecordingGoesAfter30DaysAndItsTextStays() throws {
        let store = makeStore()
        save("Old.", on: start, to: store)
        #expect(store.items.first?.audioExpires == start + 30 * day)
        store.load(now: start + 30 * day - 1)
        #expect(store.items.first?.hasAudio == true)
        #expect(audioFiles() == 1)
        store.load(now: start + 30 * day)
        #expect(store.items.map(\.text) == ["Old."])
        #expect(store.items.first?.hasAudio == false)
        #expect(store.items.first?.audioExpires == nil)
        #expect(audioFiles() == 0)
        store.load(now: start) // gone for good, whatever the clock says later
        #expect(store.items.first?.hasAudio == false)
    }

    @Test func savingADictationRemovesExpiredRecordings() {
        let store = makeStore()
        save("Old.", on: start, to: store)
        save("New.", on: start + 31 * day, to: store)
        #expect(store.items.map(\.text) == ["New.", "Old."])
        #expect(store.items.map(\.hasAudio) == [true, false])
        #expect(audioFiles() == 1)
    }

    @Test func recordingsMadeWhileTheSwitchIsOffNeverExpire() {
        let store = makeStore()
        store.setRecordingsExpire(false)
        save("Forever.", on: start, to: store)
        #expect(store.items.first?.audioExpires == nil)
        store.setRecordingsExpire(true) // only for recordings made from now on
        store.load(now: .distantFuture)
        #expect(store.items.first?.hasAudio == true)
    }

    /// Off means zclack deletes nothing by itself, also not what was saved while it was on.
    @Test func turningTheSwitchOffStopsAllAutomaticDeletion() {
        let store = makeStore()
        save("First.", on: start, to: store)
        save("Second.", on: start + day, to: store)
        // As after a relaunch, with nothing loaded yet.
        let relaunched = HistoryStore(defaults: defaults, folder: folder)
        relaunched.setRecordingsExpire(false)
        relaunched.load(now: .distantFuture)
        #expect(relaunched.items.map(\.hasAudio) == [true, true])
        #expect(relaunched.items.map(\.audioExpires) == [nil, nil])
        #expect(audioFiles() == 2)
        relaunched.setRecordingsExpire(true) // only for recordings made from now on
        save("Third.", on: start + 40 * day, to: relaunched)
        relaunched.load(now: .distantFuture)
        #expect(relaunched.items.map(\.hasAudio) == [false, true, true])
    }

    @Test func aKeptRecordingStays() throws {
        let store = makeStore()
        save("Keep.", on: start, to: store)
        store.keepRecording(try #require(store.items.first).id)
        #expect(store.items.first?.audioExpires == nil)
        store.load(now: .distantFuture)
        #expect(store.items.first?.hasAudio == true)
        #expect(audioFiles() == 1)
    }

    @Test func aCutRecordingIsMarked() {
        let store = makeStore()
        save("Long.", on: start, to: store, cut: true)
        store.load(now: start)
        #expect(store.items.first?.audioCut == true)
    }

    @Test func nothingIsMarkedWhenNoAudioIsSaved() {
        let store = makeStore()
        store.setSavesAudio(false)
        save("Text only.", on: start, to: store, cut: true)
        #expect(store.items.first?.audioExpires == nil)
        #expect(store.items.first?.audioCut == false)
    }
}
