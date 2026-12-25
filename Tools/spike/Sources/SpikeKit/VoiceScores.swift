import Foundation
import ZclackCore

/// One dictation of `zclack-spike voices` at one noise level.
public struct VoiceRow: Codable, Sendable {
    public var id: String
    public var reader: String
    /// Decibels between speech and background talk; nil without added noise.
    public var snr: Double?
    public var reference: String
    /// What the app would paste, without AI cleanup.
    public var pasted: String
    /// The Parakeet segments alone (pipeline B), and what Apple alone heard.
    public var parakeet: String
    public var apple: String
    /// Utterance ends that the voice detection found.
    public var cuts: Int
    /// The readers talking in the background, and what their clips say.
    public var backgroundReaders: [String]
    public var background: [String]

    public init(
        id: String, reader: String, snr: Double?, reference: String, pasted: String, parakeet: String, apple: String,
        cuts: Int, backgroundReaders: [String], background: [String]
    ) {
        self.id = id
        self.reader = reader
        self.snr = snr
        self.reference = reference
        self.pasted = pasted
        self.parakeet = parakeet
        self.apple = apple
        self.cuts = cuts
        self.backgroundReaders = backgroundReaders
        self.background = background
    }
}

public enum VoiceScores {
    public static func total(_ rows: [VoiceRow], _ text: KeyPath<VoiceRow, String> = \.pasted) -> WERResult {
        rows.reduce(WERResult()) { $0 + WordErrorRate.compute(reference: $1.reference, hypothesis: $1[keyPath: text]) }
    }

    /// The errors of each reader, worst first.
    public static func byReader(_ rows: [VoiceRow]) -> [(reader: String, clips: Int, result: WERResult)] {
        Dictionary(grouping: rows, by: \.reader)
            .map { (reader: $0.key, clips: $0.value.count, result: total($0.value)) }
            .sorted { ($1.result.rate, $0.reader) < ($0.result.rate, $1.reader) }
    }

    public static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Words of `text` that the speaker did not say and a background reader did, in runs of two
    /// or more that follow each other there as well. Single words are left out: "the" and "and"
    /// are in any background. The same count on a dictation without noise shows what chance gives.
    public static func backgroundWords(in text: String, reference: String, background: [String]) -> [String] {
        let heard = TextNormalizer.words(text)
        let own = pairs(TextNormalizer.words(reference))
        let theirs = background.reduce(into: Set<String>()) { $0.formUnion(pairs(TextNormalizer.words($1))) }
        var taken = Set<Int>()
        for index in heard.indices.dropLast() {
            let pair = heard[index] + " " + heard[index + 1]
            if theirs.contains(pair), !own.contains(pair) { taken.formUnion([index, index + 1]) }
        }
        return taken.sorted().map { heard[$0] }
    }

    private static func pairs(_ words: [String]) -> Set<String> {
        Set(zip(words, words.dropFirst()).map { "\($0) \($1)" })
    }

    public static func percent(_ result: WERResult) -> String {
        String(format: "%.2f%% (%d/%d)", result.rate * 100, result.errors, result.referenceWords)
    }
}
