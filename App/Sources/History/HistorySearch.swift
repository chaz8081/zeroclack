import Foundation
import Observation

/// The History window's search. Matching runs off the main thread, because it takes half a second
/// with 20,000 entries, and typing must not wait for it.
@MainActor
@Observable
final class HistorySearch {
    var query = "" {
        didSet { if query != oldValue { search() } }
    }

    /// What the list shows. While a search runs, this is still the last one's result.
    var shown: [HistoryItem] { term.isEmpty ? entries() : matches }

    /// The query that was last searched for and found nothing, for the "no results" page. It
    /// stays until a search finds something, so the page doesn't flash while one runs.
    var queryWithoutResults: String? { !term.isEmpty && matches.isEmpty ? answered : nil }

    private var matches: [HistoryItem] = []
    /// The query `matches` answers; nil until the first search ends.
    private var answered: String?
    @ObservationIgnored private let entries: () -> [HistoryItem]
    @ObservationIgnored private var task: Task<Void, Never>?

    /// `entries` returns the saved entries as they are now, newest first.
    init(entries: @escaping () -> [HistoryItem]) {
        self.entries = entries
    }

    private var term: String { Self.term(query) }

    /// Call when the saved entries changed. A deleted entry leaves the result at once, and the
    /// search runs again for the new ones.
    func entriesChanged() {
        guard !term.isEmpty else { return }
        let current = Dictionary(entries().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        matches = matches.compactMap { current[$0.id] }
        search()
    }

    /// Returns once no search is running.
    func settled() async {
        while let running = task {
            await running.value
            if running == task { return }
        }
    }

    private func search() {
        task?.cancel()
        let term = term
        guard !term.isEmpty else {
            matches = []
            answered = nil
            task = nil
            return
        }
        let searched = entries()
        // The first search has no earlier result to show: the whole list stays until it ends.
        if answered == nil { matches = searched }
        task = Task { [weak self] in
            let found = await Self.find(term, in: searched)
            // A newer keystroke has its own search.
            guard let self, !Task.isCancelled, let found else { return }
            // The entries changed meanwhile: a deleted one must not come back.
            guard self.entries() == searched else { return self.search() }
            self.matches = found
            self.answered = term
        }
    }

    nonisolated static func term(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether `text` contains `term`, ignoring case and accents.
    nonisolated static func text(_ text: String, contains term: String) -> Bool {
        text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The matching entries in their order, or nil when the search was cancelled.
    @concurrent
    nonisolated static func find(_ term: String, in entries: [HistoryItem]) async -> [HistoryItem]? {
        var found: [HistoryItem] = []
        for entry in entries {
            if Task.isCancelled { return nil }
            if text(entry.text, contains: term) { found.append(entry) }
        }
        return found
    }
}
