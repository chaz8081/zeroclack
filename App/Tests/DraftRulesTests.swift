import Foundation
import Testing
@testable import Zclack

/// What the draft should hold, as a table of events (ADR-029).
@Suite struct DraftRulesTests {
    typealias Event = DraftRules.Event

    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        /// Each event, three seconds after the one before.
        let events: [Event]
        /// What the file holds after them; nil when there is none.
        let file: String?
        var testDescription: String { name }
    }

    private static let began = Event.began(secure: false)
    private static func heard(_ text: String) -> Event { .heard(text, secure: false) }
    private static func ended(_ outcome: DraftRules.Outcome) -> Event { .ended(outcome, secure: false) }
    private static let secret = Event.heard("secret", secure: true)
    private static let before = DraftRecord(text: "before", date: Date(timeIntervalSince1970: 1))
    /// An unpasted "first", already waiting.
    private static let waiting = [began, heard("first"), ended(.waiting("First."))]

    static let cases: [Case] = [
        Case(name: "spoken text is kept", events: [began, heard("one")], file: "one"),
        Case(name: "later text replaces it", events: [began, heard("one"), heard("one two")], file: "one two"),
        Case(name: "no dictation, nothing", events: [heard("one")], file: nil),
        Case(name: "blank text is no draft", events: [began, heard("  \n")], file: nil),
        Case(name: "delivered removes it", events: [began, heard("one"), ended(.delivered)], file: nil),
        Case(name: "no words removes it", events: [began, heard("one"), ended(.nothing)], file: nil),
        Case(name: "blocked removes it", events: [began, heard("one"), ended(.blocked)], file: nil),
        Case(name: "unpasted text stays", events: waiting, file: "First."),
        Case(name: "unpasted with nothing written yet", events: [began, ended(.waiting("Late."))], file: "Late."),
        Case(name: "a later dictation keeps it", events: waiting + [began], file: "First."),
        Case(name: "and is kept beside it", events: waiting + [began, heard("two")], file: "First.\n\ntwo"),
        Case(name: "a delivered second leaves the first",
             events: waiting + [began, heard("two"), ended(.delivered)], file: "First."),
        Case(name: "a second unpasted joins the first",
             events: waiting + [began, ended(.waiting("Second."))], file: "First.\n\nSecond."),
        Case(name: "Copy or Dismiss removes it", events: waiting + [.discarded], file: nil),
        Case(name: "text taken late removes it", events: waiting + [.taken("First.")], file: nil),
        Case(name: "text taken late leaves the others",
             events: waiting + [began, ended(.waiting("Second.")), .taken("Second.")], file: "First."),
        Case(name: "also the ones after it",
             events: waiting + [began, ended(.waiting("Second.")), .taken("First.")], file: "Second."),
        Case(name: "text that is only a part of another stays",
             events: [began, ended(.waiting("First. And more.")), .taken("First.")], file: "First. And more."),
        Case(name: "text taken during a dictation keeps what is spoken",
             events: waiting + [began, heard("two"), .taken("First.")], file: "two"),
        Case(name: "Dismiss during a dictation keeps what is spoken",
             events: waiting + [began, heard("two"), .discarded], file: "two"),
        Case(name: "password field at the start", events: [.began(secure: true), heard("secret")], file: nil),
        Case(name: "password field later removes what was written", events: [began, heard("one"), secret], file: nil),
        Case(name: "and nothing after it is written", events: [began, secret, heard("secret after")], file: nil),
        Case(name: "and it does not wait on disk",
             events: [began, secret, ended(.waiting("secret kept"))], file: nil),
        Case(name: "password field only at the end",
             events: [began, heard("one"), .ended(.waiting("secret"), secure: true)], file: nil),
        Case(name: "password field leaves earlier unpasted text", events: waiting + [began, heard("two"), secret],
             file: "First."),
        Case(name: "blocked text never joins it",
             events: waiting + [began, secret, ended(.waiting("secret"))], file: "First."),
        Case(name: "the dictation after a blocked one is kept",
             events: [began, secret, ended(.blocked), began, heard("next")], file: "next"),
        Case(name: "a draft from before stays", events: [.restored(before)], file: "before"),
        Case(name: "and unpasted text joins it",
             events: [.restored(before), began, ended(.waiting("Now."))], file: "before\n\nNow."),
        Case(name: "until Dismiss", events: [.restored(before), .discarded], file: nil),
        Case(name: "switched off", events: waiting + [began, heard("two"), .switchedOff], file: nil),
        Case(name: "switched off mid-dictation writes no more", events: [began, .switchedOff, heard("one")], file: nil),
    ]

    @Test(arguments: cases) func theFileHolds(_ row: Case) {
        var rules = DraftRules()
        var file: String?
        for (index, event) in row.events.enumerated() {
            switch rules.handle(event, at: .seconds(3 * index), date: Date()) {
            case .none: break
            case .write(let record), .replace(let record): file = record.text
            case .remove: file = nil
            }
            if case .restored(let record) = event { file = record.text }
            if event == .switchedOff { file = nil }
            #expect(file?.contains("secret") != true)
        }
        #expect(file == row.file)
    }

    @Test func textBeingSpokenIsWrittenAtMostEveryTwoSeconds() {
        var rules = DraftRules()
        _ = rules.handle(.began(secure: false), at: .zero, date: Date())
        var writes: [Int] = []
        // A new text every 100 ms for ten seconds.
        for tenth in 0..<100 {
            let effect = rules.handle(.heard("word \(tenth)", secure: false), at: .milliseconds(100 * tenth), date: Date())
            if effect != .none { writes.append(tenth) }
        }
        #expect(writes == [0, 20, 40, 60, 80])
    }

    @Test func unchangedTextIsNotWrittenAgain() {
        var rules = DraftRules()
        _ = rules.handle(.began(secure: false), at: .zero, date: Date())
        #expect(rules.handle(.heard("same", secure: false), at: .zero, date: Date()) != .none)
        #expect(rules.handle(.heard("same", secure: false), at: .seconds(5), date: Date()) == .none)
    }

    @Test func takingTextOutIsAReplaceSoThatAFailureRemovesTheFile() {
        var rules = DraftRules()
        for event in Self.waiting + [Self.began] { _ = rules.handle(event, at: .zero, date: Date()) }
        _ = rules.handle(.heard("two", secure: false), at: .seconds(3), date: Date())
        guard case .replace(let record) = rules.handle(Self.secret, at: .seconds(4), date: Date()) else {
            Issue.record("not a replace")
            return
        }
        #expect(record.text == "First.")
    }

    @Test func afterAFailedWriteTheFileIsSetRightEvenIfNothingChanged() {
        var rules = DraftRules()
        _ = rules.handle(.began(secure: false), at: .zero, date: Date())
        _ = rules.handle(.heard("one", secure: false), at: .zero, date: Date())
        _ = rules.handle(.writeFailed, at: .seconds(1), date: Date())
        #expect(rules.handle(.heard("one", secure: false), at: .seconds(2), date: Date()) != .none)
    }
}
