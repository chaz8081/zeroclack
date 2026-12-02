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
        // "So, um," is a filler opener; the "uh" between commas is not in a list.
        RuleCase(input: "So, um, we, uh, should go.", expected: "We should go."),
        RuleCase(input: "Well, um, I guess so.", expected: "Well I guess so."),
        RuleCase(input: "That's it, um.", expected: "That's it."),
        RuleCase(input: "Okay. Um. Let's start.", expected: "Okay. Let's start."),
        RuleCase(input: "Hmm, let me check.", expected: "Let me check."),
        RuleCase(input: "Erm, maybe.", expected: "Maybe."),
        RuleCase(input: "uh, I don't know.", expected: "I don't know."),
        RuleCase(input: "Price is $5, uh, total.", expected: "Price is $5 total."),
        RuleCase(input: "Um, so I think, uh, we should go.", expected: "So I think we should go."),
        RuleCase(input: "We need to, uh, ship.", expected: "We need to ship."),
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
        // Filler openers at the start of the text, a sentence or a line go, with their comma.
        RuleCase(input: "So yeah, the demo went well.", expected: "The demo went well."),
        RuleCase(input: "Okay so the build is failing.", expected: "The build is failing."),
        RuleCase(input: "So basically what happened was the server ran out of disk space.",
                 expected: "What happened was the server ran out of disk space."),
        RuleCase(input: "so yeah it works", expected: "It works"),
        RuleCase(input: "ok so we ship.", expected: "We ship."),
        RuleCase(input: "So um, the plan is fine.", expected: "The plan is fine."),
        RuleCase(input: "So uh we wait.", expected: "We wait."),
        RuleCase(input: "Yeah so, it broke.", expected: "It broke."),
        RuleCase(input: "Alright so let's start.", expected: "Let's start."),
        RuleCase(input: "Basically, it works.", expected: "It works."),
        RuleCase(input: "So like, it broke.", expected: "It broke."),
        RuleCase(input: "Done. So yeah, it works.", expected: "Done. It works."),
        RuleCase(input: "Done! okay so we ship.", expected: "Done! We ship."),
        RuleCase(input: "Is it done? So basically, yes.", expected: "Is it done? Yes."),
        RuleCase(input: "First line\nyeah so the second", expected: "First line\nThe second"),
        RuleCase(input: "Okay so, alright so we go.", expected: "We go."),
        RuleCase(input: "Okay so, um, the offsite is on March 12th.", expected: "The offsite is on March 12th."),
        RuleCase(input: "Um, so yeah, the demo went well.", expected: "The demo went well."),
        RuleCase(input: "Okay, so the build is failing.", expected: "The build is failing."),
        RuleCase(input: "ok, so we ship.", expected: "We ship."),
        RuleCase(input: "OK so we ship.", expected: "We ship."),
        RuleCase(input: "Alright, so let's start.", expected: "Let's start."),
        RuleCase(input: "Yeah, so it broke.", expected: "It broke."),
        RuleCase(input: "So, um, we should go.", expected: "We should go."),
        RuleCase(input: "so, uh, we wait.", expected: "We wait."),
        RuleCase(input: "Done. Okay, so we ship.", expected: "Done. We ship."),
        // Not an opener: bare "So", mid-sentence, without the comma, all caps, or nothing after.
        RuleCase(input: "So we should go.", expected: "So we should go."),
        RuleCase(input: "So, we should go.", expected: "So, we should go."),
        RuleCase(input: "I said okay, so we left.", expected: "I said okay, so we left."),
        RuleCase(input: "OKAY so it works.", expected: "OKAY so it works."),
        RuleCase(input: "I said so yeah it works.", expected: "I said so yeah it works."),
        RuleCase(input: "It works, so basically we ship.", expected: "It works, so basically we ship."),
        RuleCase(input: "Basically it works.", expected: "Basically it works."),
        RuleCase(input: "So like it broke.", expected: "So like it broke."),
        RuleCase(input: "Okay.", expected: "Okay."),
        RuleCase(input: "Okay so.", expected: "Okay so."),
        RuleCase(input: "SO YEAH it works.", expected: "SO YEAH it works."),
        RuleCase(input: "So umbrellas are fine.", expected: "So umbrellas are fine."),
        RuleCase(input: "We met at 3 p.m. so yeah it went fine.", expected: "We met at 3 p.m. so yeah it went fine."),
        RuleCase(input: "so yeah it works", expected: "so yeah it works", continuing: true),
        RuleCase(input: "and then. So yeah, it works.", expected: "and then. It works.", continuing: true),
        // Spoken line breaks
        RuleCase(input: "Thanks for the update. New paragraph. Best, Sam", expected: "Thanks for the update.\n\nBest, Sam"),
        RuleCase(input: "First item, new line, second item.", expected: "First item\nSecond item."),
        RuleCase(input: "Here's the plan: new line. First we test.", expected: "Here's the plan:\nFirst we test."),
        RuleCase(input: "New line. Next point.", expected: "\nNext point."),
        RuleCase(input: "New paragraph", expected: "\n\n"),
        RuleCase(input: "Thanks. new line", expected: "Thanks.\n"),
        RuleCase(input: "okay new line thanks", expected: "Okay new line thanks"),
        RuleCase(input: "Let me add a new line of products.", expected: "Let me add a new line of products."),
        RuleCase(input: "ok\n\n\n\nnext", expected: "Ok\n\nNext"),
        RuleCase(input: "Hi Sam,\nThanks", expected: "Hi Sam,\nThanks"),
        // A filler between two commas keeps one comma only in a list (numbers on both sides, or
        // the list goes on), or before a spoken line break; otherwise both commas go.
        RuleCase(input: "red, um, blue, and green", expected: "Red, blue, and green"),
        RuleCase(input: "red, um, blue and green", expected: "Red, blue and green"),
        RuleCase(input: "red, um, blue or green", expected: "Red, blue or green"),
        RuleCase(input: "We need 3, um, 4 boxes.", expected: "We need 3, 4 boxes."),
        RuleCase(input: "Pick two, uh, three boxes.", expected: "Pick two, three boxes."),
        RuleCase(input: "I think, um, we, uh, go.", expected: "I think we go."),
        RuleCase(input: "It works, um, and we ship.", expected: "It works, and we ship."),
        RuleCase(input: "It works, um, we ship. And then, red.", expected: "It works we ship. And then, red."),
        RuleCase(input: "Okay, um, new line. Next.", expected: "Okay\nNext."),
        RuleCase(input: "So, um, uh, we go.", expected: "We go."),
        // Fillers are lowercase or capitalized words only; never after a digit (a unit).
        RuleCase(input: "ERM, HMM, UM and HM stay.", expected: "ERM, HMM, UM and HM stay."),
        RuleCase(input: "It is 5 um wide.", expected: "It is 5 um wide."),
        RuleCase(input: "Umm, hmmm, uhm okay.", expected: "Okay."),
        // A standalone filler question or exclamation goes with its punctuation.
        RuleCase(input: "Hmm? What did you say?", expected: "What did you say?"),
        RuleCase(input: "Uh! That hurts.", expected: "That hurts."),
        RuleCase(input: "Okay. Hmm? Fine.", expected: "Okay. Fine."),
        RuleCase(input: "Is it, um?", expected: "Is it?"),
        // Mid-sentence, a filler's "?" or "!" is not a sentence end: it goes with the filler
        // when the sentence goes on, and a "hmm?" closing the text is kept (it may be the point).
        RuleCase(input: "He said hmm? and left.", expected: "He said and left."),
        RuleCase(input: "He said um? and left.", expected: "He said and left."),
        RuleCase(input: "Okay, hmm?", expected: "Okay, hmm?"),
        RuleCase(input: "Okay, hmm? Fine.", expected: "Okay, hmm? Fine."),
        RuleCase(input: "Wow, hmm!", expected: "Wow, hmm!"),
        // "you know" as a tag question is kept.
        RuleCase(input: "It's weird, you know?", expected: "It's weird, you know?"),
        RuleCase(input: "It works, you know!", expected: "It works!"),
        RuleCase(input: "It works, you know, um.", expected: "It works."),
        // Line-break commands only as a standalone phrase.
        RuleCase(input: "New line cooks start Monday.", expected: "New line cooks start Monday."),
        RuleCase(input: "New Line Cinema released it.", expected: "New Line Cinema released it."),
        RuleCase(input: "That's it. New line items were added.", expected: "That's it. New line items were added."),
        RuleCase(input: "Done. New paragraph formatting is next.", expected: "Done. New paragraph formatting is next."),
        RuleCase(input: "Yes. New line. New paragraph. Bye", expected: "Yes.\n\nBye"),
        RuleCase(input: "One. New line. New line. Two.", expected: "One.\n\nTwo."),
        RuleCase(input: "Thanks. Um new line hello", expected: "Thanks. New line hello"),
        RuleCase(input: "Okay, um, new line, next.", expected: "Okay\nNext."),
        RuleCase(input: "Hi.\nnew line. Bye.", expected: "Hi.\n\nBye."),
        // Leading punctuation strip keeps numbers and names.
        RuleCase(input: ".5 percent is enough.", expected: ".5 percent is enough."),
        RuleCase(input: ".NET is great.", expected: ".NET is great."),
        RuleCase(input: ", so we go", expected: "So we go"),
        // A pause mark before a leading-dot word is not a pause before a sentence end.
        RuleCase(input: "We support: .NET and Java.", expected: "We support: .NET and Java."),
        RuleCase(input: "Options: .5 or 1.", expected: "Options: .5 or 1."),
        RuleCase(input: "The dose is, .5 mg.", expected: "The dose is, .5 mg."),
        RuleCase(input: "Pick one; .NET wins.", expected: "Pick one; .NET wins."),
        RuleCase(input: "... and then", expected: "And then"),
        // Trailing commas survive (the next segment continues); stray punctuation pairs collapse.
        RuleCase(input: "First we test,", expected: "First we test,"),
        RuleCase(input: "First we test, ", expected: "First we test,"),
        RuleCase(input: "Wait; .", expected: "Wait."),
        RuleCase(input: "Wow!.", expected: "Wow!"),
        RuleCase(input: "Really?.", expected: "Really?"),
        // Abbreviations don't end a sentence.
        RuleCase(input: "Apple Inc. is big.", expected: "Apple Inc. is big."),
        RuleCase(input: "See fig. two and no. 5.", expected: "See fig. two and no. 5."),
        // "no." is an abbreviation only before a number.
        RuleCase(input: "The answer is no. So yeah, we go.", expected: "The answer is no. We go."),
        RuleCase(input: "I said no. then we left.", expected: "I said no. Then we left."),
        // "i" in parentheses is not the pronoun.
        RuleCase(input: "Step (i) comes first.", expected: "Step (i) comes first."),
        RuleCase(input: "and i think", expected: "And I think"),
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
        // Spoken numbers as digits (ADR-011), after fillers are gone.
        RuleCase(
            input: "My flight lands at six forty five PM on december eighteenth, so I can meet you at the hotel around eight.",
            expected: "My flight lands at 6:45 p.m. on December 18, so I can meet you at the hotel around eight."),
        RuleCase(
            input: "Can we move our one on one to Thursday at three thirty? Something came up on Wednesday.",
            expected: "Can we move our one on one to Thursday at 3:30? Something came up on Wednesday."),
        RuleCase(input: "We need twenty um five boxes.", expected: "We need 25 boxes."),
        RuleCase(input: "december eighteenth works.", expected: "December 18 works."),
        RuleCase(input: "i'm about ten minutes late.", expected: "I'm about 10 minutes late."),
        RuleCase(input: "It went up, uh, five percent.", expected: "It went up 5%."),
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
