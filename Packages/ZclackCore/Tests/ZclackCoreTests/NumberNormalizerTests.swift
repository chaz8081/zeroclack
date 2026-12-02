import Testing
@testable import ZclackCore

struct NumberCase: Sendable, CustomTestStringConvertible {
    let input: String
    let expected: String
    var testDescription: String { input.debugDescription }
}

private func cases(_ pairs: [(String, String)]) -> [NumberCase] {
    pairs.map { NumberCase(input: $0.0, expected: $0.1) }
}

/// Inputs that stay exactly as they are.
private func unchanged(_ inputs: [String]) -> [NumberCase] {
    inputs.map { NumberCase(input: $0, expected: $0) }
}

@Suite struct NumberNormalizerTests {
    static let counts = cases([
        ("I'm running about ten minutes late.", "I'm running about 10 minutes late."),
        ("We invited twenty five people.", "We invited 25 people."),
        ("We invited twenty-five people.", "We invited 25 people."),
        ("Twenty five people signed up.", "25 people signed up."),
        ("It weighs twelve hundred pounds.", "It weighs 1,200 pounds."),
        ("We sold three thousand five hundred and twenty units.", "We sold 3,520 units."),
        ("About two hundred and fifty, give or take.", "About 250, give or take."),
        ("We need ten thousand rows.", "We need 10,000 rows."),
        ("Try twenty, thirty, forty.", "Try 20, 30, 40."),
        ("Meet at eleven.", "Meet at 11."),
        ("We march ten miles.", "We march 10 miles."),
        ("twenty\nfive", "20\nfive"),
        ("(fifteen)", "(15)"),
    ])

    static let ordinals = cases([
        ("For the tenth time.", "For the 10th time."),
        ("She works on the twenty first floor.", "She works on the 21st floor."),
        ("It is our twenty-third try.", "It is our 23rd try."),
        ("Our fifteenth anniversary.", "Our 15th anniversary."),
        ("The one hundredth visitor.", "The 100th visitor."),
        ("The eleventh, twelfth and thirteenth.", "The 11th, 12th and 13th."),
    ])

    static let leftAsWords = unchanged([
        "Order three boxes of printer paper, two packs of blue pens and one large whiteboard eraser.",
        "It's the one that adds offline model loading.",
        "Can we move our one on one?",
        "We came in second place.",
        "At first I wasn't sure.",
        "I told you a hundred times.",
        "A thousand thanks.",
        "I got hundreds of emails.",
        "She is twenty-something.",
        "We split it fifty-fifty.",
        "A nine-to-five job.",
        "One of them left.",
        "It was two thirty.",
        "Count one two.",
        "Ten five.",
        "It costs 3.5 dollars.",
        "The offsite is on March 12th.",
        "",
        "  \n",
    ])

    static let amounts = cases([
        ("It is three point five.", "It is 3.5."),
        ("Use zero point two.", "Use 0.2."),
        ("Version ten point oh five.", "Version 10.05."),
        ("We have five million users.", "We have 5 million users."),
        ("It sold two point five billion.", "It sold 2.5 billion."),
        ("Five million two hundred thousand rows.", "5,200,000 rows."),
        ("It went up five percent.", "It went up 5%."),
        ("It is twelve point five percent.", "It is 12.5%."),
        ("I'm a hundred percent sure.", "I'm 100% sure."),
        ("I'm one hundred percent sure.", "I'm 100% sure."),
        ("Fifty per cent off.", "50% off."),
        ("It costs five dollars.", "It costs $5."),
        ("It costs one dollar.", "It costs $1."),
        ("Pay twenty dollars and fifty cents.", "Pay $20.50."),
        ("Pay five dollars and five cents.", "Pay $5.05."),
        ("It was five dollars fifty.", "It was $5.50."),
        ("It costs three point five dollars.", "It costs $3.50."),
        ("It costs fifty cents.", "It costs 50 cents."),
        ("It costs five cents.", "It costs 5 cents."),
        ("They raised five million dollars.", "They raised $5 million."),
        ("It costs a hundred dollars.", "It costs $100."),
    ])

    static let amountsLeftAsWords = unchanged([
        "At this point five people left.",
        "I told you a hundred times.",
        "A hundred and fifty people came.",
    ])

    static let times = cases([
        ("My flight lands at six forty five PM.", "My flight lands at 6:45 p.m."),
        ("Call at six PM tonight.", "Call at 6 p.m. tonight."),
        ("It starts at twelve oh five am sharp.", "It starts at 12:05 a.m. sharp."),
        ("Meet at 6:45 PM today.", "Meet at 6:45 p.m. today."),
        ("Doors open at 6pm.", "Doors open at 6 p.m."),
        ("Doors open at 6:45P.M. today.", "Doors open at 6:45 p.m. today."),
        ("The slides from the three o'clock meeting.", "The slides from the 3 o'clock meeting."),
        ("Thursday at three thirty?", "Thursday at 3:30?"),
        ("Wait until twelve fifteen please.", "Wait until 12:15 please."),
        ("Around nine forty five we left.", "Around 9:45 we left."),
    ])

    static let timesLeftAsWords = unchanged([
        "Meet at 3 p.m. then we eat.",
        "We met at 6:45 p.m.",
        "See you around eight.",
        "Print three thirty-page reports.",
        "It was two thirty.",
    ])

    static let dates = cases([
        ("I land on december eighteenth, so we meet.", "I land on December 18, so we meet."),
        ("It is due the eighteenth of december.", "It is due December 18."),
        ("The offsite is March fifth twenty twenty six.", "The offsite is March 5, 2026."),
        ("June first, twenty twenty five works.", "June 1, 2025 works."),
        ("Is May first okay?", "Is May 1 okay?"),
        ("See you december twenty fifth.", "See you December 25."),
        ("Back in twenty twenty six we moved.", "Back in 2026 we moved."),
        ("It has run since nineteen ninety nine.", "It has run since 1999."),
        ("Done by two thousand eight.", "Done by 2008."),
        ("Done by two thousand and eight.", "Done by 2008."),
        ("Built in twenty oh five.", "Built in 2005."),
        ("The class of twenty ten.", "The class of 2010."),
        ("Founded in nineteen hundred.", "Founded in 1900."),
        ("Back in twenty five minutes.", "Back in 25 minutes."),
        ("We have two thousand eight people.", "We have 2,008 people."),
        // A day followed by AM/PM is a time.
        ("Call December three PM.", "Call December 3 p.m."),
    ])

    static let datesLeftAsWords = unchanged([
        "We may first check the logs.",
        "She has twenty twenty vision.",
        "We march on.",
    ])

    static let digitRuns = cases([
        ("Call me at five five five one two three four.", "Call me at 5551234."),
        ("The code is four two seven nine.", "The code is 4279."),
        ("Dial nine one one.", "Dial 911."),
        ("Room five oh five.", "Room 505."),
        ("Agent zero zero seven.", "Agent 007."),
    ])

    static let digitRunsLeftAsWords = unchanged([
        "Count one two.",
        "Five five five twenty.",
    ])

    static let values = cases([
        ("I have two cats.", "I have 2 cats."),
        ("It's the one that works.", "It's the 1 that works."),
        ("First, we go.", "1st, we go."),
        ("zero", "0"),
        ("It was two thirty.", "It was two thirty."),
        ("a hundred times", "100 times"),
        ("a thousand thanks", "1,000 thanks"),
        ("six forty five PM", "6:45 p.m."),
        ("It is due the third of May.", "It is due May 3."),
    ])

    static let proseCases = counts + ordinals + leftAsWords + amounts + amountsLeftAsWords
        + times + timesLeftAsWords + dates + datesLeftAsWords + digitRuns + digitRunsLeftAsWords

    @Test(arguments: proseCases)
    func prose(_ number: NumberCase) {
        #expect(NumberNormalizer.normalize(number.input, style: .prose) == number.expected)
    }

    @Test(arguments: values)
    func valuesStyle(_ number: NumberCase) {
        #expect(NumberNormalizer.normalize(number.input, style: .values) == number.expected)
    }

    @Test(arguments: proseCases)
    func proseIsIdempotent(_ number: NumberCase) {
        let once = NumberNormalizer.normalize(number.input, style: .prose)
        #expect(NumberNormalizer.normalize(once, style: .prose) == once)
    }
}
