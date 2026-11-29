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
])
func normalizesForWER(input: String, expected: [String]) {
    #expect(TextNormalizer.words(input) == expected)
}
