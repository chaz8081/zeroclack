import Testing
@testable import ZclackCore

struct RuleCase: Sendable, CustomTestStringConvertible {
    let input: String
    let expected: String
    var continuing = false
    var testDescription: String { input.debugDescription }
}

@Suite struct RuleCleanerTests {
    static let cases: [RuleCase] = [
        // Fillers
        RuleCase(input: "um so I was thinking", expected: "So I was thinking"),
        RuleCase(input: "Um, so I was thinking.", expected: "So I was thinking."),
        RuleCase(input: "I think, um, we should go.", expected: "I think we should go."),
        RuleCase(input: "We should, uh, leave at 5.", expected: "We should leave at 5."),
        RuleCase(input: "So, um, we, uh, should go.", expected: "So we should go."),
        RuleCase(input: "Well, um, I guess so.", expected: "Well I guess so."),
        RuleCase(input: "That's it, um.", expected: "That's it."),
        RuleCase(input: "Okay. Um. Let's start.", expected: "Okay. Let's start."),
        RuleCase(input: "Hmm, let me check.", expected: "Let me check."),
        RuleCase(input: "Erm, maybe.", expected: "Maybe."),
        RuleCase(input: "uh, I don't know.", expected: "I don't know."),
        RuleCase(input: "Price is $5, uh, total.", expected: "Price is $5 total."),
        RuleCase(input: "Um.", expected: ""),
        RuleCase(input: "um uh hmm", expected: ""),
        RuleCase(input: "Hm.", expected: ""),
        RuleCase(input: "Uh-huh, that works.", expected: "Uh-huh, that works."),
        RuleCase(input: "Take an umbrella.", expected: "Take an umbrella."),
        RuleCase(input: "The umpire said no.", expected: "The umpire said no."),
        RuleCase(input: "So, you know, it works.", expected: "So it works."),
        RuleCase(input: "You know, I think it's fine.", expected: "I think it's fine."),
        RuleCase(input: "It works, you know.", expected: "It works."),
        RuleCase(input: "Sounds good. you know, whatever.", expected: "Sounds good. Whatever."),
        RuleCase(input: "Do you know the answer?", expected: "Do you know the answer?"),
        RuleCase(input: "Do you know, the answer is yes.", expected: "Do you know, the answer is yes."),
        // Spoken line breaks
        RuleCase(input: "Thanks for the update. New paragraph. Best, Sam", expected: "Thanks for the update.\n\nBest, Sam"),
        RuleCase(input: "First item, new line, second item.", expected: "First item\nSecond item."),
        RuleCase(input: "Here's the plan: new line first we test.", expected: "Here's the plan:\nFirst we test."),
        RuleCase(input: "New line. Next point.", expected: "\nNext point."),
        RuleCase(input: "New paragraph", expected: "\n\n"),
        RuleCase(input: "Thanks. new line", expected: "Thanks.\n"),
        RuleCase(input: "okay new line thanks", expected: "Okay new line thanks"),
        RuleCase(input: "Let me add a new line of products.", expected: "Let me add a new line of products."),
        RuleCase(input: "ok\n\n\n\nnext", expected: "Ok\n\nNext"),
        RuleCase(input: "Hi Sam,\nThanks", expected: "Hi Sam,\nThanks"),
        // Spacing and punctuation
        RuleCase(input: "Hello world . How are you ?", expected: "Hello world. How are you?"),
        RuleCase(input: "Hello   world", expected: "Hello world"),
        RuleCase(input: "We need eggs , milk , and bread.", expected: "We need eggs, milk, and bread."),
        RuleCase(input: "Hello,, world", expected: "Hello, world"),
        RuleCase(input: "It's fine, .", expected: "It's fine."),
        RuleCase(input: "Is it ready ?", expected: "Is it ready?"),
        RuleCase(input: "Wait... what?", expected: "Wait... what?"),
        // Capitals
        RuleCase(input: "hello. how are you", expected: "Hello. How are you"),
        RuleCase(input: "i think i'm ready", expected: "I think I'm ready"),
        RuleCase(input: "i'll call you, i promise.", expected: "I'll call you, I promise."),
        RuleCase(input: "That is, i.e. the plan.", expected: "That is, i.e. the plan."),
        RuleCase(input: "It costs 3.5 dollars.", expected: "It costs 3.5 dollars."),
        RuleCase(input: "Meet at 3 p.m. then we eat.", expected: "Meet at 3 p.m. then we eat."),
        RuleCase(input: "Dr. smith is here.", expected: "Dr. smith is here."),
        RuleCase(input: "and then we left.", expected: "and then we left.", continuing: true),
        RuleCase(input: "um and then", expected: "and then", continuing: true),
        RuleCase(input: "Already capitalized.", expected: "Already capitalized.", continuing: true),
        RuleCase(input: "", expected: ""),
    ]

    @Test(arguments: cases)
    func cleans(_ rule: RuleCase) {
        #expect(RuleCleaner.clean(rule.input, continuing: rule.continuing) == rule.expected)
    }

    @Test(arguments: cases)
    func isIdempotent(_ rule: RuleCase) {
        let once = RuleCleaner.clean(rule.input, continuing: rule.continuing)
        #expect(RuleCleaner.clean(once, continuing: rule.continuing) == once)
    }

    @Test func neverChangesNumbersOrNegations() {
        let text = "I don't think, um, we can't ship 3 builds by June 5."
        let cleaned = RuleCleaner.clean(text)
        for word in ["don't", "can't", "3", "5", "June"] {
            #expect(cleaned.contains(word), "\(word) missing from \(cleaned)")
        }
    }
}
