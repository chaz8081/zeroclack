import Foundation
import SwiftData
import Testing
@testable import Zclack

/// The History window's search, which runs off the main thread.
@MainActor
@Suite struct HistorySearchTests {
    private final class Entries {
        var items: [HistoryItem]
        init(_ texts: [String]) { items = texts.map(Self.item) }

        static func item(_ text: String) -> HistoryItem {
            HistoryItem(
                id: UUID(), date: Date(), text: text, outcome: .pasted, duration: 1, refined: false,
                aiCleanup: false, hasAudio: false)
        }
    }

    private let entries = Entries(["Café on Friday.", "Buy milk.", "A CAFE near the office."])

    private func makeSearch() -> HistorySearch {
        let entries = entries
        return HistorySearch { entries.items }
    }

    private func texts(_ search: HistorySearch) -> [String] { search.shown.map(\.text) }

    @Test func matchesIgnoreCaseAndAccentsAndKeepTheirOrder() async {
        let search = makeSearch()
        search.query = "  cafe "
        await search.settled()
        #expect(texts(search) == ["Café on Friday.", "A CAFE near the office."])
        #expect(search.queryWithoutResults == nil)
    }

    @Test func typingDoesNotWaitForTheSearch() async {
        let search = makeSearch()
        search.query = "milk"
        // Nothing has run yet: the list is as it was.
        #expect(texts(search).count == 3)
        await search.settled()
        #expect(texts(search) == ["Buy milk."])
    }

    @Test func aNewerKeystrokeWins() async {
        let search = makeSearch()
        search.query = "milk"
        search.query = "friday"
        await search.settled()
        #expect(texts(search) == ["Café on Friday."])
        search.query = ""
        #expect(texts(search).count == 3)
    }

    @Test func aCancelledSearchGivesNoResult() async {
        let items = entries.items
        let task = Task { () -> [HistoryItem]? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await HistorySearch.find("milk", in: items)
        }
        #expect(await task.value == nil)
    }

    @Test func anEntryDeletedDuringASearchDoesNotComeBack() async {
        let search = makeSearch()
        search.query = "cafe"
        entries.items.removeFirst() // before the search ends, and before anyone says so
        await search.settled()
        #expect(texts(search) == ["A CAFE near the office."])
    }

    @Test func aDeletedEntryLeavesTheResultAtOnce() async {
        let search = makeSearch()
        search.query = "cafe"
        await search.settled()
        entries.items.removeFirst()
        search.entriesChanged()
        #expect(texts(search) == ["A CAFE near the office."])
        await search.settled()
        #expect(texts(search) == ["A CAFE near the office."])
    }

    @Test func aNewEntryJoinsTheResult() async {
        let search = makeSearch()
        search.query = "milk"
        await search.settled()
        entries.items.insert(Entries.item("Oat milk."), at: 0)
        search.entriesChanged()
        await search.settled()
        #expect(texts(search) == ["Oat milk.", "Buy milk."])
    }

    @Test func noResultsShowsOnlyAfterASearchAndStaysWhileTheNextOneRuns() async {
        let search = makeSearch()
        search.query = "zebra"
        #expect(search.queryWithoutResults == nil) // still searching
        await search.settled()
        #expect(search.queryWithoutResults == "zebra")
        search.query = "zebras"
        #expect(search.queryWithoutResults == "zebra")
        await search.settled()
        #expect(search.queryWithoutResults == "zebras")
        search.query = "milk"
        await search.settled()
        #expect(search.queryWithoutResults == nil)
    }

    /// The main thread's time for a keystroke with 20,000 saved entries: `items(matching:)`, which
    /// the window called in its body before, against what it does now. Run with
    /// `TEST_RUNNER_ZCLACK_SEARCH_TIMING=1`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ZCLACK_SEARCH_TIMING"] == "1"))
    func timePerKeystroke() async throws {
        let suite = "dev.zclack.tests.search.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appending(path: "zclack-search-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = HistoryStore(defaults: defaults, folder: folder)
        store.setEnabled(true)
        store.record(.init(text: "First.", outcome: .pasted, duration: 1, refined: true, aiCleanup: false), audio: nil)
        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: HistorySchemaV2.self),
                configurations: [HistoryStore.configuration(in: folder)])
            let sentence = "Let's move the review to Thursday and send the notes to the whole team afterwards. "
            for index in 1..<20_000 {
                container.mainContext.insert(HistoryEntry(
                    id: UUID(), date: Date(timeIntervalSince1970: Double(index)),
                    text: "\(index). " + String(repeating: sentence, count: 1 + index % 4), outcome: "pasted",
                    duration: 1, refined: true, aiCleanup: false, audioFile: nil))
            }
            try container.mainContext.save()
        }
        store.load()
        #expect(store.items.count == 20_000)

        let clock = ContinuousClock()
        let search = HistorySearch { store.items }
        var before: [Duration] = []
        var after: [Duration] = []
        var whole: [Duration] = []
        let word = "thursdax"
        for length in 1...word.count {
            let query = String(word.prefix(length))
            before.append(clock.measure { _ = store.items(matching: query) })
            let start = clock.now
            after.append(clock.measure {
                search.query = query
                _ = search.shown
                _ = search.queryWithoutResults
            })
            await search.settled()
            whole.append(start.duration(to: clock.now))
        }
        print("TIMING main thread before: \(before)")
        print("TIMING main thread after: \(after)")
        print("TIMING until the result is shown: \(whole)")
        print("TIMING deletion during a search: \(clock.measure { search.entriesChanged() })")
    }
}
