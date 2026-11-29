import Testing
@testable import ZclackCore

@Test(arguments: [
    ("Hello, World!", ["hello", "world"]),
    ("It\u{2019}s 23% done.", ["it's", "twenty", "three", "percent", "done"]),
    ("state-of-the-art", ["state", "of", "the", "art"]),
    ("1,000 apples", ["one", "thousand", "apples"]),
    ("Rock & roll", ["rock", "and", "roll"]),
    ("pi is 3.14", ["pi", "is", "three", "point", "fourteen"]),
    ("'quoted'", ["quoted"]),
    ("   ", []),
    ("hello\u{2014}world", ["hello", "world"]),
    ("pages 3\u{2013}5", ["pages", "three", "five"]),
    ("and/or", ["and", "or"]),
    // times
    ("Thursday at 3:30?", ["thursday", "at", "three", "thirty"]),
    ("Thursday at three thirty", ["thursday", "at", "three", "thirty"]),
    ("6:45 PM", ["six", "forty", "five", "pm"]),
    ("6:45 p.m.", ["six", "forty", "five", "pm"]),
    ("8:05", ["eight", "oh", "five"]),
    ("10:00", ["ten"]),
    ("ten o'clock", ["ten"]),
    // ordinals
    ("December 18th", ["december", "eighteenth"]),
    ("2nd", ["second"]),
    ("21st", ["twenty", "first"]),
    ("3rd", ["third"]),
    ("12th", ["twelfth"]),
    ("40th", ["fortieth"]),
    ("eighteenth", ["eighteenth"]),
    // currency
    ("$2,450 dollars", ["two", "thousand", "four", "hundred", "fifty", "dollars"]),
    ("$5", ["five", "dollars"]),
    // abbreviations
    ("Dr. Patel", ["doctor", "patel"]),
    ("Mr.", ["mister"]),
    ("Mrs.", ["missus"]),
    // letter-digit boundaries
    ("Q1", ["q", "one"]),
    ("Argon2", ["argon", "two"]),
    ("bcrypt", ["bcrypt"]),
    ("MP3", ["mp", "three"]),
    // plain numbers stay cardinal (years are not special-cased)
    ("extension 4417", ["extension", "four", "thousand", "four", "hundred", "seventeen"]),
    ("2027", ["two", "thousand", "twenty", "seven"]),
])
func normalizesForWER(input: String, expected: [String]) {
    #expect(TextNormalizer.words(input) == expected)
}
