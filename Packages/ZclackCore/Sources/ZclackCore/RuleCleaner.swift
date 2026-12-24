import Foundation

/// Pass 3, deterministic part (spec §4.3, ADR-010). Filler words and filler openers ("so yeah",
/// "okay so") go, spoken "new line" / "new paragraph" become line breaks, spacing and sentence capitals are fixed. Spoken numbers
/// become digits (`NumberNormalizer`, ADR-011). Never lowercases, never changes a number's value or a negation, and is idempotent: `clean` repeats its passes until the
/// text stops changing. Leading and trailing line breaks are kept (a stretch may start with
/// "new line"), and so is a trailing comma (the next stretch continues the sentence); the caller
/// trims the final text.
public enum RuleCleaner {
    /// Passes after which `clean` stops even if the text still changes. Real text settles in one
    /// or two; the cap only guards against a rule pair that undoes each other.
    static let maxPasses = 5

    /// - Parameter continuing: the text continues a sentence begun in earlier text, so its first
    ///   word keeps its case.
    public static func clean(_ text: String, continuing: Bool = false) -> String {
        var current = text
        for _ in 0..<maxPasses {
            let next = pass(current, continuing: continuing)
            if next == current { break }
            current = next
        }
        return current
    }

    static func pass(_ text: String, continuing: Bool) -> String {
        // Openers before fillers, so "So um, the plan" still sees "so um". Fillers before line
        // breaks, so "Thanks. Um, new line." still sees the command after punctuation.
        var result = removeFillerOpeners(from: text, continuing: continuing)
        result = removeFillers(from: result)
        result = replaceSpokenLineBreaks(in: result)
        // Numbers after fillers, so "twenty um five" is one number (ADR-011).
        result = NumberNormalizer.normalize(result, style: .prose)
        result = fixSpacing(result)
        result = capitalizeSentences(result, continuing: continuing)
        return capitalizePronounI(result)
    }

    // MARK: Seams

    /// Words that, opening a pass-2 segment, continue the sentence the segment before it ended.
    static let seamConjunctions: Set<String> = ["and", "but", "or", "so", "because"]

    /// Pass 2 transcribes each segment on its own, so a pause mid-sentence ends the first
    /// segment with "." and starts the next with a capital ("The ID is missing." / "But it
    /// should…"). When `right` (the next segment's text) opens with "and", "but", "or", "so" or
    /// "because" as a word of its own, followed by another word on the same line, the two are one
    /// sentence: `left`'s final "." becomes "," and the conjunction is lowercased ("The ID is
    /// missing," / "but it should…"). Returns nil when the seam stays as it is: `left` ends
    /// otherwise ("?", "!", "...", an abbreviation like "p.m.", a line break), the conjunction
    /// carries punctuation ("So, we…") or is in capitals ("OR", "AND"). Trailing spaces and tabs
    /// on `left` are dropped. Applying it again changes nothing (`left` then ends with ",").
    ///
    /// `left` may be the whole text so far: only its end is inspected, and it is copied only
    /// when the seam is joined.
    public static func joinedAtSeam(left: String, right: String) -> (left: String, right: String)? {
        let conjunction = right.prefix { $0.isLetter }
        let rest = right.dropFirst(conjunction.count)
        guard conjunction.count <= 7, seamConjunctions.contains(conjunction.lowercased()),
              conjunction == conjunction.lowercased() || conjunction.dropFirst() == conjunction.dropFirst().lowercased(),
              let space = rest.first, space == " " || space == "\t",
              let next = rest.drop(while: { $0 == " " || $0 == "\t" }).first, next.isLetter || next.isNumber,
              let end = left.lastIndex(where: { $0 != " " && $0 != "\t" }), left[end] == "."
        else { return nil }
        let body = left[..<end]
        guard body.last != ".", let wordStart = body.lastIndex(where: \.isWhitespace).map(body.index(after:)) ?? body.indices.first,
              !isAbbreviation(String(body[wordStart...]), before: right)
        else { return nil }
        return (String(body) + ",", conjunction.lowercased() + rest)
    }

    /// Longest restart fragment `droppingRestartAtSeam` removes, in words.
    static let maxSeamRestartWords = 4

    /// One-word fragments that are dropped: words that start a clause but cannot finish one in
    /// dictation ("I…", "The…", "We…"). Answer words ("Yes.", "No.", "Right.", "Okay.") are not
    /// listed: "Right. / Right now we…" says two different things.
    static let seamRestartStarters: Set<String> = [
        "i", "i'm", "i'd", "i'll", "i've", "we", "we're", "you", "he", "she", "they", "it", "it's", "let's",
        "the", "a", "an", "my", "our", "your", "his", "their", "this", "these", "those",
        "and", "but", "or", "so", "because", "if", "when", "to", "can", "could", "would", "should", "will",
        "what", "how", "where", "who",
    ]

    /// Last words of a 2-4-word fragment that is dropped: words a dictated sentence cannot end
    /// with, so the fragment is unfinished ("I want to.", "We should.", "I don't.", "Can you send
    /// the."). Not words that can end one: "Thank you.", "I agree.", "It works.", "I love you."
    /// stay, though the next segment starts with them.
    static let seamRestartEnders: Set<String> = [
        // Articles and possessives.
        "a", "an", "the", "my", "your", "our", "their", "its",
        // Prepositions, including the "to" of an infinitive. Not particles that end phrasal verbs
        // ("Come in.", "Turn it on.").
        "to", "of", "at", "for", "with", "from", "by", "into", "onto", "than",
        // Conjunctions. Not "so" ("I think so.") or "when" ("Tell me when.").
        "and", "but", "or", "nor", "because", "if", "although", "unless",
        // Modals and auxiliaries, and their negated forms.
        "can", "could", "would", "should", "will", "shall", "may", "might", "must", "do", "does", "did",
        "can't", "cannot", "couldn't", "wouldn't", "shouldn't", "won't", "mustn't", "don't", "doesn't",
        "didn't", "isn't", "aren't", "wasn't", "weren't", "haven't", "hasn't", "hadn't",
        // Subject pronouns and contractions that need a verb or more after them.
        "i", "we", "they", "he", "she", "i'm", "i'd", "i'll", "i've", "we're", "we'll", "we've", "they're",
        "you're", "he's", "she's", "it's", "that's", "there's", "let's",
    ]

    /// A restart split by a pause (ADR-013): pass 2 ends one segment with the words the speaker
    /// then says again, in full, at the start of the next ("I want to." / "I want to say thanks.").
    /// The model cleans one segment at a time, so it never sees both. Returns `left` without the
    /// repeated words (and their punctuation, and spaces before them), or nil when the seam stays
    /// as it is. A fragment is dropped only when all of these hold:
    /// - it is the whole last sentence of `left`: it starts after a line break, after ".", "!" or
    ///   "?" that ends a sentence (not "Dr." or "p.m."), or at the start of `left` unless
    ///   `continuing` (the text before `left` stops mid-sentence); and it has 1 to
    ///   `maxSeamRestartWords` words: a lone word only if it is in `seamRestartStarters`, more
    ///   only if the last one is in `seamRestartEnders` (cannot end a sentence);
    /// - the text before it does not end with a question (`endsWithQuestion`; `afterQuestion`: the
    ///   text before `left` does), since "Can we ship? We can." is an answer, not a restart;
    /// - `left` does not end with "?", "!" or a line break (a question or exclamation is complete),
    ///   and the dropped text has no opening quote or bracket;
    /// - `right`, on its first line, starts with the same words (punctuation ignored; case ignored
    ///   only for the first word, which may lose its sentence capital), and goes on in the same
    ///   sentence with at least one more word ("Yes. / Yes." stays: an exact repeat may be meant).
    ///
    /// Every dropped word is said again right after it, so the words, numbers, negations and names
    /// of the text are the same sets as before. Repeats are dropped until none is left ("I want.
    /// I want. / I want to go" drops both), so applying it again changes nothing. The result may
    /// be empty (the whole segment was the restart).
    public static func droppingRestartAtSeam(
        left: String, right: String, continuing: Bool = false, afterQuestion: Bool = false
    ) -> String? {
        let head = seamHead(right)
        var kept = Substring(left)
        while let cut = restartCut(kept, head: head, continuing: continuing, afterQuestion: afterQuestion) {
            kept = kept[..<cut]
        }
        // An opening quote or bracket would leave its closing one behind.
        guard kept.endIndex != left.endIndex, !left[kept.endIndex...].contains(where: { "\u{201C}\"([".contains($0) })
        else { return nil }
        // Numbers are read by value across words, so a repeated word can still count differently
        // ("It costs twenty." / "It costs twenty five dollars." has 20 and 25): only drop what the
        // guard's checks accept (numbers, negations, names, line breaks).
        let verdict = CleanupGuard.verdict(
            original: TranscriptSnapshot.join([left, right]),
            candidate: TranscriptSnapshot.join([String(kept), right]), maxChangeRatio: 1)
        return verdict == .accepted ? String(kept) : nil
    }

    /// `droppingRestartAtSeam` between the sentences of one segment. Pass 2 hears the speech
    /// around a pause together (ADR-020), so a restart is usually inside a segment: "I want to. I
    /// want to say thanks." → "I want to say thanks." The same careful conditions apply; the
    /// sentence after a dropped one gets a capital.
    static func droppingRestarts(in text: String, continuing: Bool = false, afterQuestion: Bool = false) -> String {
        var text = text
        var index = text.startIndex
        while let period = text[index...].firstIndex(of: ".") {
            index = text.index(after: period)
            let right = text[index...].drop { $0 == " " || $0 == "\t" }
            guard right.startIndex != index, !right.isEmpty,
                  let kept = droppingRestartAtSeam(
                    left: String(text[..<index]), right: String(right), continuing: continuing, afterQuestion: afterQuestion)
            else { continue }
            let start = kept.isEmpty ? !continuing : endsSentence(kept)
            text = TranscriptSnapshot.join([kept, start ? TranscriptMerger.capitalizingFirst(String(right)) : String(right)])
            // The sentence before may be the same restart: look at its period again.
            index = kept.lastIndex(of: ".").flatMap { $0.samePosition(in: text) } ?? text.startIndex
        }
        return text
    }

    /// `text` ends a sentence, so text after it starts one: it is empty, or ends (before trailing
    /// spaces) with a line break, "!", "?", or a "." that does not close an abbreviation.
    static func endsSentence(_ text: String) -> Bool {
        guard let end = text.lastIndex(where: { $0 != " " && $0 != "\t" }) else { return true }
        let last = text[end]
        if "\n!?".contains(last) { return true }
        guard last == "." else { return false }
        let word = text[..<end].reversed().prefix { !$0.isWhitespace }.reversed()
        return !isAbbreviation(String(word), before: "")
    }

    /// The last mark of `text` is "?", before any spaces, line breaks, closing quotes and brackets.
    static func endsWithQuestion(_ text: some StringProtocol) -> Bool {
        text.last { !$0.isWhitespace && !"\"'\u{201D}\u{2019})]".contains($0) } == "?"
    }

    /// Where `left` should end without its last sentence, if that sentence is a restart of the
    /// segment that follows (`head`: its first words, see `seamHead`).
    private static func restartCut(
        _ left: Substring, head: [Substring], continuing: Bool, afterQuestion: Bool
    ) -> Substring.Index? {
        func untilLast(_ text: Substring, where keep: (Character) -> Bool) -> Substring {
            text[..<(text.lastIndex(where: keep).map(text.index(after:)) ?? text.startIndex)]
        }
        let trimmed = untilLast(left) { $0 != " " && $0 != "\t" }
        guard let last = trimmed.last, !"?!\n".contains(last) else { return nil }
        // The fragment's own closing marks ("to.", "to...", "to,", "to -").
        let body = untilLast(trimmed) { !".,;:…-— \t".contains($0) }
        // Words of the last sentence, read backwards; more than the maximum is no restart.
        var index = body.endIndex
        var words: [Substring] = []
        while true {
            while index > body.startIndex, " \t".contains(body[body.index(before: index)]) {
                index = body.index(before: index)
            }
            // The start of `left` starts a sentence only if the text before it ended one.
            guard index > body.startIndex else {
                if continuing || afterQuestion { return nil }
                break
            }
            let mark = body[body.index(before: index)]
            if mark == "\n" {
                // An answer on its own line ("Can we ship?\nWe can.") is one too.
                let before = body[..<index]
                if before.allSatisfy(\.isWhitespace) ? afterQuestion : endsWithQuestion(before) { return nil }
                break
            }
            let end = index
            while index > body.startIndex, !" \t\n".contains(body[body.index(before: index)]) {
                index = body.index(before: index)
            }
            let word = body[index..<end]
            if let next = words.first, ".!?".contains(mark),
               mark != "." || !isAbbreviation(String(word.dropLast()), before: " " + next)
            {
                // A short answer to a question ("Can we ship? We can.") is not a restart.
                if mark == "?" { return nil }
                index = end // the sentence before ends with this word
                break
            }
            words.insert(word, at: 0)
            if words.count > maxSeamRestartWords { return nil }
        }
        let count = words.count
        guard count > 0, head.count > count,
              count == 1
                ? seamRestartStarters.contains(seamComparable(words[0]).lowercased())
                : seamRestartEnders.contains(seamComparable(words[count - 1]).lowercased()),
              // The repeat goes on in its sentence, with a word.
              let lastRepeated = head[count - 1].last, !".!?".contains(lastRepeated),
              head[count].contains(where: { $0.isLetter || $0.isNumber })
        else { return nil }
        for (offset, (word, repeated)) in zip(words, head).enumerated() {
            let a = seamComparable(word)
            let b = seamComparable(repeated)
            guard !a.isEmpty, offset == 0 ? a.lowercased() == b.lowercased() : a == b else { return nil }
        }
        return untilLast(left[..<index]) { $0 != " " && $0 != "\t" }.endIndex
    }

    /// The first `maxSeamRestartWords + 1` words of `right`'s first line.
    private static func seamHead(_ right: String) -> [Substring] {
        let line = Substring(right).prefix { $0 != "\n" }
        return Array(line.split(maxSplits: maxSeamRestartWords + 1, whereSeparator: { $0 == " " || $0 == "\t" })
            .prefix(maxSeamRestartWords + 1))
    }

    /// A word for restart matching: curly apostrophes straightened, quotes, brackets and
    /// sentence marks trimmed from its edges; "$", "%" and inner marks kept ("$5" is not "5").
    static func seamComparable(_ word: Substring) -> String {
        word.replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?…\"“”()[]-—"))
    }

    // MARK: Spoken line breaks

    /// "new line" / "new paragraph" said as their own phrase: at the start of a line or right
    /// after punctuation (where the recognizer heard a pause), and followed by punctuation or the
    /// end of the line. Never inside a phrase ("a new line of products", "New Line Cinema",
    /// "new line items"). Consecutive commands ("New line. New paragraph.") all count. Sentence
    /// ending punctuation and a colon before the break are kept; a comma or semicolon is dropped.
    static func replaceSpokenLineBreaks(in text: String) -> String {
        let ns = text as NSString
        var result = ""
        var cursor = 0
        for match in Patterns.lineBreakRun.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let before = ns.substring(with: match.range(at: 1))
            if !before.isEmpty, ".!?:".contains(before) { result += before }
            let commands = ns.substring(with: match.range(at: 2))
            for command in Patterns.lineBreakCommand.matches(
                in: commands, range: NSRange(location: 0, length: (commands as NSString).length))
            {
                let kind = (commands as NSString).substring(with: command.range(at: 1)).lowercased()
                result += kind == "paragraph" ? "\n\n" : "\n"
            }
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    // MARK: Filler openers

    /// "so yeah", "so basically", "okay so", "ok so", "so um", "so uh", "yeah so", "alright so"
    /// (the last six also with a comma inside: "Okay, so", "So, um"; "OK so" in capitals too),
    /// and "basically," / "so like," (only with the comma), with a comma after them, opening the
    /// text, a line, or a sentence (after ". ", "! " or "? "; not after an abbreviation like
    /// "p.m."). Lowercase or capitalized only ("SO YEAH" stays), and only when a word follows.
    /// Never mid-sentence, never a bare "So", "So," or "Okay". A run of openers goes at once ("Okay so,
    /// alright so we go" → "We go"). Text continuing an earlier sentence keeps an opener at its
    /// very start: that is mid-sentence. The capital for the word after comes from
    /// `capitalizeSentences`.
    static func removeFillerOpeners(from text: String, continuing: Bool) -> String {
        let ns = text as NSString
        var result = ""
        var cursor = 0
        for match in Patterns.fillerOpeners.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if continuing, match.range.location == 0 { continue }
            let boundary = match.range(at: 1)
            let period: unichar = 0x2E
            if boundary.length > 0, ns.character(at: boundary.location) == period,
               !periodEndsSentence(
                   after: ns.substring(to: boundary.location), before: ns.substring(from: boundary.location + 1))
            {
                continue
            }
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += ns.substring(with: boundary)
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    /// A "." between `text` and `next` ends a sentence: the word before it is not an abbreviation.
    private static func periodEndsSentence(after text: String, before next: String) -> Bool {
        let word = text.reversed().prefix { !$0.isWhitespace }.reversed()
        return !isAbbreviation(String(word), before: next)
    }

    // MARK: Fillers

    /// "um", "uh", "erm", "hmm" (any length, lowercase or capitalized) as whole words; not
    /// "uh-huh", "umbrella", all-caps "UM"/"HMM", or a filler right after a number ("5 um", a
    /// unit). Between two commas one comma stays only in a list (see `keepsComma`: "red, um,
    /// blue, and green" → "red, blue, and green"), else both go ("I think, um, we go" → "I think
    /// we go"); a standalone
    /// "Hmm?" or "Uh!" goes with its punctuation; otherwise the commas around it go. Mid-sentence,
    /// a filler's "?" or "!" goes with it when the sentence goes on ("He said hmm? and left." →
    /// "He said and left."), and a "hmm?"/"hmm!" otherwise stays ("Okay, hmm?"). "you know"
    /// only as its own phrase: between commas, after sentence punctuation and followed by a
    /// comma, or closing a statement (not a "…, you know?" tag question).
    static func removeFillers(from text: String) -> String {
        var result = replace(Patterns.standaloneFillerQuestion, in: text, with: "$1 ")
        result = replace(Patterns.fillerMarkBeforeContinuation, in: result, with: "")
        result = removeFillersBetweenCommas(from: result)
        result = replace(Patterns.filler, in: result, with: " ")
        result = replace(Patterns.youKnowBetweenCommas, in: result, with: " ")
        result = replace(Patterns.youKnowOpening, in: result, with: "$1 ")
        result = replace(Patterns.youKnowClosing, in: result, with: "")
        return result
    }

    /// Fillers between two commas: one comma stays where `keepsComma` says, else both go.
    static func removeFillersBetweenCommas(from text: String) -> String {
        let ns = text as NSString
        var result = ""
        var cursor = 0
        for match in Patterns.fillerBetweenCommas.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let end = match.range.location + match.range.length
            let keep = keepsComma(before: ns.substring(to: match.range.location), after: ns.substring(from: end))
            result += keep ? "," : " "
            cursor = end
        }
        result += ns.substring(from: cursor)
        return result
    }

    /// Words after the filler's second comma searched for a list going on.
    static let listLookahead = 6

    /// For a filler between commas, with `before` the text up to the first comma and `after`
    /// the text after the second: one comma stays when the filler sits in a list, so its items
    /// don't merge. That is, the words on either side are numbers ("3, um, 4 boxes"); or within
    /// the next `listLookahead` words on the line, before a sentence ends, another comma or
    /// "and" / "or" follows ("red, um, blue, and green"); or a spoken line break follows, which
    /// needs the comma as its pause. Fillers ahead, and their commas, don't count. Plain code,
    /// not a regex, so there is nothing to backtrack.
    static func keepsComma(before: String, after: String) -> Bool {
        let previous = before.reversed().prefix { !$0.isWhitespace }.reversed()
        // Each filler ahead sits between words (a run of fillers is one match), so twice the
        // lookahead, plus one, covers `listLookahead` words.
        let tokens = Array(after.prefix { $0 != "\n" }
            .split(maxSplits: 2 * listLookahead + 1, whereSeparator: { $0 == " " || $0 == "\t" })
            .prefix(2 * listLookahead + 1))
        let words = tokens.enumerated().filter { !isFillerToken($0.element) }.prefix(listLookahead)
        guard let next = words.first?.element else { return false }
        if isNumberToken(Substring(previous)), isNumberToken(next) { return true }
        if words.count >= 2, next.lowercased() == "new",
           ["line", "paragraph"].contains(
               words[words.startIndex + 1].element.trimmingCharacters(in: .punctuationCharacters).lowercased())
        {
            return true
        }
        for (offset, token) in words {
            let word = token.trimmingCharacters(in: .punctuationCharacters).lowercased()
            if word == "and" || word == "or" { return true }
            guard let last = token.last else { continue }
            if ".!?;:".contains(last) { return false }
            if last == ",", offset + 1 < tokens.count, !isFillerToken(tokens[offset + 1]) { return true }
        }
        return false
    }

    private static func isFillerToken(_ token: Substring) -> Bool {
        let word = String(token.trimmingCharacters(in: .punctuationCharacters))
        return Patterns.wholeFiller.firstMatch(in: word, range: NSRange(location: 0, length: (word as NSString).length)) != nil
    }

    private static let numberWords: Set<String> = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "twenty", "thirty", "forty", "fifty", "hundred", "thousand",
    ]

    private static func isNumberToken(_ token: Substring) -> Bool {
        token.contains(where: \.isNumber)
            || numberWords.contains(token.trimmingCharacters(in: .punctuationCharacters).lowercased())
    }

    // MARK: Spacing

    static func fixSpacing(_ text: String) -> String {
        var result = replace(Patterns.spaceRuns, in: text, with: " ")
        result = replace(Patterns.spaceBeforePunctuation, in: result, with: "$1")
        result = replace(Patterns.repeatedCommas, in: result, with: ",")
        result = replace(Patterns.pauseBeforeSentenceEnd, in: result, with: "$1")
        result = replace(Patterns.strayMarkAfterSentenceEnd, in: result, with: "$1")
        result = replace(Patterns.periodAfterSentenceEnd, in: result, with: "$1")
        result = replace(Patterns.leadingPunctuation, in: result, with: "")
        result = replace(Patterns.trailingSpaces, in: result, with: "")
        result = replace(Patterns.spacedLineBreak, in: result, with: "\n")
        result = replace(Patterns.extraLineBreaks, in: result, with: "\n\n")
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
    }

    // MARK: Capitals

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "st", "vs", "etc", "approx", "jr", "sr",
        "inc", "ltd", "co", "ft", "fig", "mt",
    ]

    /// Uppercases the first letter of the text (unless `continuing`), after a line break, and
    /// after ". ", "! " or "? " that ends a sentence. Never lowercases.
    static func capitalizeSentences(_ text: String, continuing: Bool) -> String {
        var chars = Array(text)
        var capitalizeNext = !continuing
        for index in chars.indices {
            let character = chars[index]
            if capitalizeNext, character.isLetter {
                let upper = String(character).uppercased()
                if upper.count == 1 { chars[index] = Character(upper) }
                capitalizeNext = false
            } else if capitalizeNext, character.isNumber {
                capitalizeNext = false
            }
            if character == "\n" {
                capitalizeNext = true
            } else if "!?.".contains(character), endsSentence(chars, at: index) {
                capitalizeNext = true
            }
        }
        return String(chars)
    }

    /// Whitespace follows, and a "." does not close an abbreviation ("Dr.", "e.g.", "p.m.").
    private static func endsSentence(_ chars: [Character], at index: Int) -> Bool {
        guard index + 1 < chars.count, chars[index + 1].isWhitespace else { return false }
        guard chars[index] == "." else { return true }
        var start = index
        while start > 0, !chars[start - 1].isWhitespace { start -= 1 }
        return !isAbbreviation(String(chars[start..<index]), before: String(chars[(index + 1)...].prefix(2)))
    }

    /// `word` (the text before a ".", with `next` after it) is an abbreviation like "Dr" or
    /// "e.g": the "." after it does not end a sentence. "No." only before a number ("No. 5");
    /// otherwise it is the word "no" ending a sentence ("The answer is no. We go.").
    private static func isAbbreviation(_ word: String, before next: String) -> Bool {
        let word = word.drop { !$0.isLetter && !$0.isNumber }.lowercased()
        if word == "no" {
            let following = next.drop { $0 == " " || $0 == "\t" }
            return following.count < next.count && following.first?.isNumber == true
        }
        return word.contains(".") || abbreviations.contains(word)
    }

    /// "i", "i'm", "i'll", "i've", "i'd" → "I…"; not "i.e.", "(i)" or "i" inside a word.
    static func capitalizePronounI(_ text: String) -> String {
        replace(Patterns.pronounI, in: text, with: "I")
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// Compiled once. NSRegularExpression is immutable, thread-safe and Sendable.
    private enum Patterns {
        /// One filler word. Not part of a longer word, and not right after a number ("5 um").
        /// Possessive quantifiers: a letter can't follow the word anyway, so giving back an "m"
        /// or "h" never helps a match.
        static let fillerWord = #"(?<![\w'’-])(?<!\d[ \t])(?:[Uu]m++|[Uu]h++m*+|[Ee]r++m++|[Hh]m++)(?![\w'’-])"#
        /// A filler word removed on its own, keeping the punctuation after it: not a "hmm" with
        /// its own "?" or "!" ("Okay, hmm?" is a question).
        static let removableFillerWord =
            #"(?<![\w'’-])(?<!\d[ \t])(?:[Uu]m++|[Uu]h++m*+|[Ee]r++m++|[Hh]m++(?![ \t]*[?!]))(?![\w'’-])"#
        /// One or more fillers in a row ("um, uh"). Atomic separator and possessive repeat: once
        /// matched, a run is never split again. Without them, an enclosing pattern that fails
        /// after a long run (no "?" after it, no closing comma) retries every way of splitting
        /// the run's separators, which takes exponential time (17 s for 16 fillers).
        static let fillerRun = "\(fillerWord)(?:(?>[ \\t]*,?[ \\t]*)\(fillerWord))*+"
        static let removableFillerRun = "\(removableFillerWord)(?:(?>[ \\t]*,?[ \\t]*)\(removableFillerWord))*+"

        /// One filler opener; "like" and "basically" only with a comma right after.
        /// "so um" / "so uh" and "okay so" and the like may have a comma inside ("So, um",
        /// "Okay, so"); "so yeah" and the like may not. "OK so" in capitals too.
        static let fillerOpener =
            #"(?:[Ss]o(?:[ \t]++(?:yeah|basically|like(?=,))|,?+[ \t]++(?:um|uh))|(?:[Oo]kay|[Oo]k|OK|[Yy]eah|[Aa]lright),?+[ \t]++so|[Bb]asically(?=,))(?![\w'’-])"#
        /// Openers at a line start or after sentence punctuation (group 1), with their commas,
        /// followed by a word. Atomic separator and possessive repeat, as in `fillerRun`: when no
        /// word follows the run, the match fails without retrying shorter runs.
        static let fillerOpeners = regex(
            "(^|[.!?][ \\t]++)(?:\(fillerOpener)(?>[ \\t]*+,?[ \\t]*+))++(?=[\\p{L}\\p{N}$])",
            [.anchorsMatchLines])

        static let lineBreakRun = regex(
            #"(^|[.!?,;:])[ \t]*+((?:new (?:paragraph|line)(?=[ \t]*(?:[.!?,;:]|$))[.!?,;:]*+[ \t]*+)++)"#,
            [.caseInsensitive, .anchorsMatchLines])
        static let lineBreakCommand = regex(#"new (paragraph|line)"#, [.caseInsensitive])

        static let standaloneFillerQuestion = regex(
            "(^|[.!?:;])[ \\t]*\(fillerRun)[ \\t]*[?!]+", [.anchorsMatchLines])
        /// Mid-sentence (standalone ones are gone by now), followed by a lowercase word.
        static let fillerMarkBeforeContinuation = regex(
            "(?:,[ \\t]*)?\(fillerRun)[ \\t]*[?!]++(?=[ \\t]+\\p{Ll})")
        static let fillerBetweenCommas = regex(",[ \\t]*\(removableFillerRun)[ \\t]*,")
        /// A whole token that is one filler word.
        static let wholeFiller = regex(#"^(?:[Uu]m++|[Uu]h++m*+|[Ee]r++m++|[Hh]m++)$"#)
        static let filler = regex("(?:,[ \\t]*)?\(removableFillerRun)(?:[ \\t]*,)?[ \\t]*")
        static let youKnowBetweenCommas = regex(#",[ \t]*[Yy]ou know[ \t]*,[ \t]*"#)
        static let youKnowOpening = regex(
            #"(^|[.;!?])[ \t]*[Yy]ou know[ \t]*,[ \t]*"#, [.anchorsMatchLines])
        static let youKnowClosing = regex(#",[ \t]*you know(?=[ \t]*[.!])"#)

        static let spaceRuns = regex(#"[ \t]+"#)
        /// Not before the "." of ".5" or ".NET".
        static let spaceBeforePunctuation = regex(#" ++([,;:!?]|\.(?!\w))"#)
        static let repeatedCommas = regex(#",(?:[ \t]*+,)++"#)
        /// ", ." / "; ." / ":;." → "."; not before ".5" or ".NET" ("Options: .5 or 1").
        static let pauseBeforeSentenceEnd = regex(#"(?:[,;:][ \t]*+)++([.!?])(?!\w)"#)
        static let strayMarkAfterSentenceEnd = regex(#"([.!?])[ \t]+[.,](?![\w.])"#)
        /// "!." / "?." → "!" / "?"; "..." is kept.
        static let periodAfterSentenceEnd = regex(#"(?<![.])([.!?])\.(?![.])"#)
        /// Spaces, commas, semicolons, colons, "..." and a lone "." at the start of a line; not the
        /// "." of ".5" or ".NET".
        static let leadingPunctuation = regex(
            #"^(?:[ \t,;:]|\.{3}|\.(?!\w))++"#, [.anchorsMatchLines])
        static let trailingSpaces = regex(#"[ \t]+$"#, [.anchorsMatchLines])
        static let spacedLineBreak = regex(#"[ \t]*+\n[ \t]*+"#)
        static let extraLineBreaks = regex(#"\n{3,}"#)

        static let pronounI = regex(#"(?<![\w'’.(-])i(?![\w-]|\.\w|\))"#)

        static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
            try! NSRegularExpression(pattern: pattern, options: options)
        }
    }
}
