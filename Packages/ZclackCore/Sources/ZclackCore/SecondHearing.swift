import Foundation

/// Checks what pass 2 wrote when it heard speech again together with what followed (ADR-020).
/// Now and then Parakeet leaves out a whole phrase of the longer audio, which it had written when
/// it heard that part alone (ADR-024).
enum SecondHearing {
    /// This many words gone in one place are a lost phrase. Fewer can be a correction.
    static let lostPhrase = 3

    /// Whether `text` still says what `before` says, give or take a few words. `new` is what came
    /// after it, heard alone: it shows where the words of `before` end. A phrase that only `new` has
    /// does not count, because Parakeet can invent words when it hears a short piece (ADR-026).
    static func keepsTheWords(of before: String, then new: String, in text: String) -> Bool {
        let earlier = TextNormalizer.words(before)
        return !WordAlignment
            .gaps(from: earlier + TextNormalizer.words(new), to: TextNormalizer.words(text), atLeast: lostPhrase)
            .contains { min($0.old.upperBound, earlier.count) - $0.old.lowerBound >= lostPhrase }
    }
}
