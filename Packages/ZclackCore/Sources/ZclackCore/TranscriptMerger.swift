import Foundation
import Synchronization

/// Builds what the panel shows and what gets inserted (spec §4.2). Pass-2 segments replace the
/// pass-1 words whose midpoint falls inside the audio pass 2 heard; every other pass-1 word
/// stays, unless it is a word pass 2 has already written next to a pause (`isHeard`). Segments
/// are ordered by time, so out-of-order pass-2 results land in place. A segment sent again with
/// the same index (pass 2 heard it once more, with the speech after a pause) replaces the
/// earlier one and its cleaned text.
///
/// Refinement mode shows a pass-1 final word as tentative only while pass 2 may still replace
/// it. A word no segment covers, but which lies before the end of the latest coverage, fell in
/// audio pass 2 never heard (silence to the detector, or a segment pass 2 skipped): it is final.
/// Pass 2 works through segments in order, so no earlier segment is still coming.
public struct TranscriptMerger: Sendable {
    /// True for the Apple-only fallback, where pass-1 final text is the final text.
    public let pass1FinalIsConfirmed: Bool
    /// Joins a sentence that pass 2 split at a pause between two adjacent segments
    /// (`RuleCleaner.joinedAtSeam`: "missing." / "But it…" → "missing, but it…"). On with the
    /// cleanup rules.
    public let joinsSentencesAtSeams: Bool
    /// Drops a restart that pass 2 split at a pause from the end of the segment before
    /// (`RuleCleaner.droppingRestartAtSeam`: "I want to." / "I want to say thanks." → "I want to
    /// say thanks."), between adjacent segments. On with the cleanup rules (ADR-013).
    public let dropsRestartsAtSeams: Bool
    /// The run ended normally: every word left is the final text (see `finalize()`).
    public private(set) var isFinished = false
    private var finalWords: [TimedWord] = []
    private var finalEnd: TimeInterval = 0
    private var volatileWords: [TimedWord] = []
    private var segments: [Int: ConfirmedSegment] = [:]
    /// Each segment's text as pass 2 wrote it, before `restoreSkippedPhrases`.
    private var written: [Int: String] = [:]
    private var cleaned: [Int: String] = [:]
    private let restartCache = RestartCache()

    public init(pass1FinalIsConfirmed: Bool, joinsSentencesAtSeams: Bool = false, dropsRestartsAtSeams: Bool = false) {
        self.pass1FinalIsConfirmed = pass1FinalIsConfirmed
        self.joinsSentencesAtSeams = joinsSentencesAtSeams
        self.dropsRestartsAtSeams = dropsRestartsAtSeams
    }

    /// Takes in an event, and returns the segments that changed: a pass-2 segment, or the segments
    /// that got back a phrase only pass 1 heard (`SkippedPhrases`). Their text needs cleaning.
    @discardableResult
    public mutating func apply(_ event: TranscriptEvent) -> [ConfirmedSegment] {
        switch event {
        case .pass1(let result) where result.isFinal:
            finalWords.append(contentsOf: result.words)
            finalEnd = max(finalEnd, result.span.end)
            // A final result replaces the unfinished one for its audio. Apple times every word of
            // an unfinished result with the span of all of it, which runs on into a pause, so go
            // by where the words start: by midpoint a whole sentence could stay and be repeated.
            volatileWords.removeAll { $0.span.start < finalEnd - Self.sameTime }
            // Pass 1's final words can come after pass 2's text for the same audio.
            return segments.values
                .filter { $0.coverage.start < result.span.end && $0.coverage.end > result.span.start }
                .sorted { $0.index < $1.index }
                .compactMap { restoreSkippedPhrases(in: $0.index) }
        case .pass1(let result):
            volatileWords = result.words.filter { $0.span.midpoint >= finalEnd }
            return []
        case .pass2(let segment):
            let before = segments[segment.index]?.text
            written[segment.index] = segment.text
            segments[segment.index] = segment
            let restored = restoreSkippedPhrases(in: segment.index)
            if before != segments[segment.index]?.text { cleaned[segment.index] = nil }
            return [restored ?? segment]
        }
    }

    /// Puts the phrases back that pass 2 skipped in this segment. Returns the segment if its text
    /// changed.
    private mutating func restoreSkippedPhrases(in index: Int) -> ConfirmedSegment? {
        guard var segment = segments[index], let written = written[index] else { return nil }
        let heard = finalWords.filter { Self.isCovered($0, by: [segment]) }
        let text = SkippedPhrases.restored(in: written, from: heard.map(\.text))
        guard text != segment.text else { return nil }
        segment.text = text
        segments[index] = segment
        cleaned[index] = nil
        return segment
    }

    /// Pass-3 text for a segment; shown and inserted in place of its pass-2 text.
    public mutating func applyCleaned(index: Int, text: String) {
        guard segments[index] != nil else { return }
        cleaned[index] = text
    }

    /// A segment's text as it is now (cleaned, where available); nil for an unknown segment. A
    /// slow cleanup result is out of date when this is no longer the text it started from.
    public func currentText(ofSegment index: Int) -> String? {
        cleaned[index] ?? segments[index]?.text
    }

    /// The (cleaned, where available) text of the segments before `segmentIndex`, at most the last
    /// `maxCharacters` characters: context for cleaning that segment.
    public func contextBefore(segmentIndex index: Int, maxCharacters: Int = 300) -> String {
        let text = segments.values
            .filter { $0.index < index }
            .sorted { $0.index < $1.index }
            .map { cleaned[$0.index] ?? $0.text }
            .joined(separator: " ")
        return String(text.suffix(maxCharacters))
    }

    /// The run finished before the stop deadline: nothing will refine the remaining words, so
    /// all of them render as confirmed. The text does not change.
    public mutating func finalize() {
        isFinished = true
    }

    private var orderedSegments: [ConfirmedSegment] {
        segments.values.sorted { ($0.coverage.start, $0.index) < ($1.coverage.start, $1.index) }
    }

    /// The end of the latest speech either pass has written down (0 before the first word).
    public var heardThrough: TimeInterval {
        max(finalEnd, volatileWords.map(\.span.end).max() ?? 0, segments.values.map(\.coverage.end).max() ?? 0)
    }

    /// The pass-1 final words shown because pass 2 did not hear them.
    public var wordsOnlyPass1Heard: [TimedWord] {
        let ordered = orderedSegments
        return finalWords.filter { !Self.isHeard($0, by: ordered) }
    }

    public var snapshot: TranscriptSnapshot {
        let ordered = orderedSegments
        let refinedThrough = ordered.map(\.coverage.end).max() ?? -.infinity
        func finalStyle(_ word: TimedWord) -> TranscriptSnapshot.Style {
            pass1FinalIsConfirmed || isFinished || word.span.midpoint < refinedThrough ? .confirmed : .tentative
        }
        let volatileStyle: TranscriptSnapshot.Style = isFinished ? .confirmed : .tentative

        var pieces = ordered.map {
            Piece(
                start: $0.coverage.start, end: $0.coverage.end, tokens: Self.tokens(cleaned[$0.index] ?? $0.text),
                style: .confirmed, isSegment: true, index: $0.index)
        }
        for word in finalWords where !Self.isHeard(word, by: ordered) {
            pieces.append(Piece(
                start: word.span.start, end: word.span.end, tokens: [word.text], style: finalStyle(word),
                isSegment: false))
        }
        for word in Self.unheard(volatileWords, by: ordered) {
            pieces.append(Piece(
                start: word.span.start, end: word.span.end, tokens: [word.text], style: volatileStyle,
                isSegment: false))
        }
        // Stable sort: equal start times keep insertion order (segments, then finals, then volatile).
        let sorted = pieces.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)

        var runs: [TranscriptSnapshot.Run] = []
        var previousSegment: Piece?
        // The last run ends with a segment's text, with no pass-1 word after it (a segment
        // whose text is empty, such as one that was only a filler, does not count).
        var runEndsWithSegment = false
        // The latest adjacent segments (the last one ends the last run), for dropping restarts.
        var chain: [ChainedSegment] = []
        for piece in sorted {
            var tokens = piece.tokens
            if piece.isSegment, let previous = previousSegment, Self.mayShareSeamWord(previous, piece) {
                let overlap = Self.seamOverlap(previous.tokens, tokens)
                if overlap > 0 {
                    // A repeated word right before a line break: keep the break and what follows.
                    let rest = tokens[overlap - 1].drop { !$0.isNewline }
                    tokens.removeFirst(overlap)
                    if !rest.isEmpty { tokens.insert(String(rest), at: 0) }
                }
            }
            previousSegment = piece.isSegment ? piece : nil
            guard !tokens.isEmpty else { continue }
            var text = TranscriptSnapshot.join(tokens)
            if dropsRestartsAtSeams, piece.isSegment, runEndsWithSegment, let index = piece.index {
                var dropped = false
                while let previous = chain.last, let last = runs.last,
                      let kept = droppingRestart(from: previous, before: index, right: text)
                {
                    dropped = true
                    if kept.isEmpty {
                        // The whole segment went: back to the text before it, as it was before that
                        // segment's seam join ("closed," goes back to "closed."). The segment
                        // before it may end with the same restart ("I want to." / "I want to." /
                        // "I want to go."): try again.
                        runs = previous.runsBefore
                        runEndsWithSegment = previous.runEndedBefore
                        chain.removeLast()
                        if !runEndsWithSegment { break }
                    } else {
                        // The last run ends with that segment's text: put the shorter text in its place.
                        let before = last.text.dropLast(previous.text.count)
                        let end = before.lastIndex { $0 != " " && $0 != "\t" }.map(before.index(after:)) ?? before.startIndex
                        runs[runs.count - 1].text = TranscriptSnapshot.join([String(before[..<end]), kept])
                        chain[chain.count - 1].text = kept
                        break
                    }
                }
                // The text before now ends a sentence: this segment starts one.
                if dropped, RuleCleaner.endsSentence(runs.last?.text ?? "") { text = Self.capitalizingFirst(text) }
            }
            var link: ChainedSegment?
            if piece.isSegment, let index = piece.index {
                let before = runs.last?.text ?? ""
                link = ChainedSegment(
                    index: index, text: "", continues: !RuleCleaner.endsSentence(before),
                    afterQuestion: RuleCleaner.endsWithQuestion(before),
                    runsBefore: runs, runEndedBefore: runEndsWithSegment)
            }
            // A word said again after the pause, inside the sentence: "send the." / "The report."
            if dropsRestartsAtSeams, piece.isSegment, runEndsWithSegment, let last = runs.last,
               let single = RepeatedWords.droppingAtSeam(left: last.text, right: text)
            {
                runs[runs.count - 1].text = single.left
                text = single.right
            }
            if joinsSentencesAtSeams, piece.isSegment, runEndsWithSegment, let last = runs.last,
               let joined = RuleCleaner.joinedAtSeam(left: last.text, right: text)
            {
                runs[runs.count - 1].text = joined.left
                text = joined.right
            }
            if var link {
                link.text = text
                if !runEndsWithSegment { chain.removeAll() }
                chain.append(link)
                if chain.count > Self.maxRestartChain { chain.removeFirst() }
            } else {
                chain.removeAll()
            }
            runEndsWithSegment = piece.isSegment
            if let last = runs.last, last.style == piece.style {
                runs[runs.count - 1].text = TranscriptSnapshot.join([last.text, text])
            } else {
                runs.append(TranscriptSnapshot.Run(text: text, style: piece.style))
            }
        }
        return TranscriptSnapshot(runs: runs)
    }

    /// Coverages never overlap. They touch at a forced cut, or when two detector boundaries are
    /// closer than 2 × padding (the right segment's leading padding stops where the left one's
    /// trailing padding ended). Only there can a word appear in both segments, and only if the
    /// left one does not end a sentence. Anywhere else a repeat is real speech ("Should we go?
    /// No." / "No, we should stay.") and is kept.
    private static func mayShareSeamWord(_ left: Piece, _ right: Piece) -> Bool {
        guard right.start - left.end < 0.001, let last = left.tokens.last?.last else { return false }
        return !".?!".contains(last)
    }

    /// How many tokens at the start of `right` repeat the end of `left` (at most `maxTokens`),
    /// compared without case or punctuation. Punctuation-only tokens never match. Only text next
    /// to the seam counts: a left token's part after its last line break, a right token's part
    /// before its first one.
    static func seamOverlap(_ left: [String], _ right: [String], maxTokens: Int = 3) -> Int {
        let limit = min(maxTokens, left.count, right.count)
        guard limit > 0 else { return 0 }
        let left = left.map { String($0.split(separator: "\n", omittingEmptySubsequences: false).last ?? "") }
        let right = right.map { String($0.split(separator: "\n", omittingEmptySubsequences: false).first ?? "") }
        for count in stride(from: limit, through: 1, by: -1) {
            let tail = left.suffix(count).map(comparable)
            let head = right.prefix(count).map(comparable)
            if tail == head, !tail.contains("") { return count }
        }
        return 0
    }

    private static func comparable(_ token: String) -> String {
        String(token.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func tokens(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    }

    /// Two times this close are the same time.
    private static let sameTime: TimeInterval = 0.001

    /// How many words at the edge of a segment `isHeard` compares.
    private static let edgeWords = 3

    /// Whether pass 2 has a pass-1 final word: its midpoint is covered, or it is a word at the
    /// edge of a segment that pass 1 stretched over the pause next to it. Apple's words follow
    /// each other without gaps, so a word next to a pause gets all of it ("and" 4.1–6.4 s, said
    /// at 6.0), and its midpoint can fall between two segments that both leave it out of their
    /// audio. A word that reaches into a segment without being at that edge of its text stays:
    /// pass 2 did not hear it.
    private static func isHeard(_ word: TimedWord, by segments: [ConfirmedSegment]) -> Bool {
        if isCovered(word, by: segments) { return true }
        let text = comparable(word.text)
        guard !text.isEmpty else { return false }
        return segments.contains { segment in
            guard word.span.start < segment.coverage.end, word.span.end > segment.coverage.start else { return false }
            let words = tokens(segment.text)
            let edge = word.span.midpoint < segment.coverage.start ? words.prefix(edgeWords) : words.suffix(edgeWords)
            if edge.contains(where: { comparable($0) == text }) { return true }
            // The passes write numbers differently: "2" and "two".
            guard (text + edge.joined()).contains(where: \.isNumber) else { return false }
            let spoken = TextNormalizer.words(word.text)
            return !spoken.isEmpty && TextNormalizer.words(edge.joined(separator: " ")).contains(spoken)
        }
    }

    /// The unfinished words pass 2 has not confirmed yet. When every word has the same span (an
    /// unfinished result as Apple sends it), the span says nothing about single words: the words
    /// that match the end of the confirmed text go, and the rest (said since) stay, after it.
    private static func unheard(_ words: [TimedWord], by segments: [ConfirmedSegment]) -> [TimedWord] {
        if let span = words.first?.span, words.allSatisfy({ $0.span == span }) {
            let overlapping = segments.filter { $0.coverage.start < span.end && $0.coverage.end > span.start }
            let confirmed = overlapping.flatMap { tokens($0.text) }.suffix(words.count + 8).map(comparable)
            let heard = confirmedPrefix(of: words.map { comparable($0.text) }, endOf: Array(confirmed))
            if heard > 0, let end = overlapping.map(\.coverage.end).max() {
                let rest = TimeSpan(start: max(span.start, end), end: max(span.end, end))
                return words.dropFirst(heard).map { TimedWord(text: $0.text, span: rest) }
            }
        }
        return words.filter { !isCovered($0, by: segments) }
    }

    /// How many words at the start of `words` say the same as the end of `confirmed`, allowing for
    /// words the two passes heard differently: the length whose best alignment scores highest (a
    /// match is 1, a different, missing or extra word -1). 0 when nothing scores above 0.
    static func confirmedPrefix(of words: [String], endOf confirmed: [String]) -> Int {
        // scores[j]: the best alignment of the words so far with confirmed text ending at j.
        var scores = [Int](repeating: 0, count: confirmed.count + 1)
        var best = (length: 0, score: 0)
        for (index, word) in words.enumerated() {
            var next = [-(index + 1)]
            for (column, other) in confirmed.enumerated() {
                let same = !word.isEmpty && word == other
                next.append(max(scores[column] + (same ? 1 : -1), scores[column + 1] - 1, next[column] - 1))
            }
            scores = next
            if let score = scores.last, score > 0, score >= best.score { best = (index + 1, score) }
        }
        return best.length
    }

    private static func isCovered(_ word: TimedWord, by segments: [ConfirmedSegment]) -> Bool {
        let mid = word.span.midpoint
        return segments.contains { $0.coverage.start <= mid && mid < $0.coverage.end }
    }

    private struct Piece {
        var start: TimeInterval
        var end: TimeInterval
        var tokens: [String]
        var style: TranscriptSnapshot.Style
        var isSegment: Bool
        /// The segment's index; nil for a pass-1 word.
        var index: Int? = nil
    }

    // MARK: Restarts across a pause (ADR-013)

    /// How many adjacent segments back a chain of restarts is followed.
    static let maxRestartChain = 4

    /// A segment as shown, with what a restart drop needs: whether the text before it stopped
    /// mid-sentence or ended with a question (before its seam join), and the runs from before it.
    private struct ChainedSegment {
        var index: Int
        var text: String
        var continues: Bool
        var afterQuestion: Bool
        var runsBefore: [TranscriptSnapshot.Run]
        var runEndedBefore: Bool
    }

    /// `previous`'s text without a restart that the segment `index` (text `right`) repeats, or nil.
    /// Cached: every snapshot asks again, and a drop runs the guard's checks.
    private func droppingRestart(from previous: ChainedSegment, before index: Int, right: String) -> String? {
        let key = RestartCache.Key(
            leftIndex: previous.index, rightIndex: index, left: previous.text, right: right,
            continuing: previous.continues, afterQuestion: previous.afterQuestion)
        return restartCache.value(for: key) {
            RuleCleaner.droppingRestartAtSeam(
                left: previous.text, right: right, continuing: previous.continues, afterQuestion: previous.afterQuestion)
        }
    }

    /// `text` with its first character uppercased when it is a lowercase letter.
    static func capitalizingFirst(_ text: String) -> String {
        guard let first = text.first, first.isLetter, first.isLowercase else { return text }
        let upper = String(first).uppercased()
        return upper.count == 1 ? upper + text.dropFirst() : text
    }
}

/// Restart decisions by seam, shared by copies of a merger. Bounded: when full, a new decision
/// takes the place of the oldest one.
final class RestartCache: Sendable {
    struct Key: Hashable, Sendable {
        var leftIndex: Int
        var rightIndex: Int
        var left: String
        var right: String
        var continuing: Bool
        var afterQuestion: Bool
    }

    private struct Entries {
        var values: [Key: String?] = [:]
        /// The keys in `values`, oldest first from `next` once it is full.
        var keys: [Key] = []
        var next = 0
    }

    private let capacity: Int
    private let entries = Mutex(Entries())

    init(capacity: Int = 1_024) {
        self.capacity = capacity
    }

    func value(for key: Key, compute: () -> String?) -> String? {
        if let cached = entries.withLock({ $0.values[key] }) { return cached }
        let value = compute()
        entries.withLock {
            guard $0.values.updateValue(value, forKey: key) == nil else { return }
            if $0.keys.count < capacity {
                $0.keys.append(key)
            } else {
                $0.values[$0.keys[$0.next]] = nil
                $0.keys[$0.next] = key
                $0.next = ($0.next + 1) % capacity
            }
        }
        return value
    }
}
