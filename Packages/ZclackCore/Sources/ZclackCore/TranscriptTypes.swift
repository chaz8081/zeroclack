import Foundation

extension TimeSpan {
    public var midpoint: TimeInterval { (start + end) / 2 }
}

/// Pass-1 output with word timings (the app pipeline's pass 1).
public struct Pass1Result: Sendable, Equatable {
    /// The recognizer's text, verbatim.
    public var text: String
    public var words: [TimedWord]
    public var span: TimeSpan
    /// Final results will not change again; volatile ones are replaced by the next result.
    public var isFinal: Bool

    public init(text: String, words: [TimedWord], span: TimeSpan, isFinal: Bool) {
        self.text = text
        self.words = words
        self.span = span
        self.isFinal = isFinal
    }
}

/// Pass-2 text for one closed utterance. `coverage` is the audio pass 2 heard (the padded cut);
/// pass-1 words whose midpoint falls inside it are replaced by `text`.
public struct ConfirmedSegment: Sendable, Equatable {
    public var index: Int
    public var text: String
    public var coverage: TimeSpan

    public init(index: Int, text: String, coverage: TimeSpan) {
        self.index = index
        self.text = text
        self.coverage = coverage
    }
}

public enum TranscriptEvent: Sendable, Equatable {
    case pass1(Pass1Result)
    case pass2(ConfirmedSegment)
}

/// What the panel shows: runs of text, confirmed (primary color) or tentative (gray).
public struct TranscriptSnapshot: Sendable, Equatable {
    public enum Style: Sendable, Equatable {
        case confirmed
        case tentative
    }

    public struct Run: Sendable, Equatable {
        public var text: String
        public var style: Style

        public init(text: String, style: Style) {
            self.text = text
            self.style = style
        }
    }

    public var runs: [Run]

    public init(runs: [Run]) {
        self.runs = runs
    }

    public static let empty = TranscriptSnapshot(runs: [])

    public var isEmpty: Bool { runs.isEmpty }
    /// The text that would be inserted now.
    public var text: String { Self.join(runs.map(\.text)) }

    /// Joins pieces of text with a space, except next to a line break.
    static func join(_ pieces: [String]) -> String {
        var result = ""
        for piece in pieces where !piece.isEmpty {
            if !result.isEmpty, result.last?.isNewline == false, piece.first?.isNewline == false { result += " " }
            result += piece
        }
        return result
    }
}
