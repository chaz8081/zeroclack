# Spoken numbers as digits (inverse text normalization)

> **Record.** Design of 2026-12-01, built as [ADR-011](../../../DECISIONS.md#adr-011-spoken-numbers-as-digits). For zclack as it is now, read [the architecture](../../architecture.md).

- **Date:** 2026-12-01
- **Status:** Design approved by the owner (2026-12-01)
- **Context:** In the owner's check (`docs/records/checks/2026-12-01-text-cleanup.md`), numbers were
  sometimes typed as words ("five" instead of "5"). Apple SpeechAnalyzer and Parakeet emit them
  that way, and pass 3 (ADR-010) never changes numbers. Sample d09: "My flight lands at six forty
  five PM on december eighteenth, so I can meet you at the hotel around eight."
- **Goal:** spoken numbers written as digits where a writer would use digits, deterministically,
  offline, with no new dependencies. Style follows AP, adjusted for dictation.

## 1. Forms

The normalizer scans word tokens left to right and tries the longest form first. Examples use
`→` for "becomes"; `=` means "stays as is".

| Form | Converts | Examples |
|---|---|---|
| Time with AM/PM | Hour 1–12, optional minutes, then "am"/"pm" in any spelling ("AM", "pm", "a.m.", "P.M.") | "six forty five PM" → "6:45 p.m."; "six PM" → "6 p.m."; "twelve oh five am" → "12:05 a.m." |
| Time, digits | A digit time already written with AM/PM is restyled | "6:45 PM" → "6:45 p.m."; "6pm" → "6 p.m." (a sentence period after "PM." merges into "p.m.") |
| Time, o'clock | Hour 1–12 + "o'clock" | "three o'clock" → "3 o'clock" |
| Time, bare | Hour 1–12 + minutes, right after a time word: at, by, until, till, from, before, after, around | "at three thirty" → "at 3:30"; "until twelve fifteen" → "until 12:15" |
| Date | Month + day 1–31 (cardinal or ordinal); "the" + ordinal day + "of" + month; optional year after (with or without a comma) | "december eighteenth" → "December 18"; "the eighteenth of december" → "December 18"; "March fifth twenty twenty six" → "March 5, 2026" |
| Year | Year words right after a date, or after in, since, by, of, until, from, before, after | "in twenty twenty six" → "in 2026"; "since nineteen ninety nine" → "since 1999"; "by two thousand eight" → "by 2008"; "in twenty oh five" → "in 2005" |
| Money | Number or decimal + "dollar(s)"; then "and" + 1–99 + "cent(s)", or 1–99 that ends the phrase (punctuation or end of text follows); a number + "cent(s)" alone; a scale word stays | "five dollars" → "$5"; "twenty dollars and fifty cents" → "$20.50"; "five dollars fifty." → "$5.50."; "three point five dollars" → "$3.50"; "fifty cents" → "50 cents"; "five million dollars" → "$5 million"; "a hundred dollars" → "$100" |
| Percent | Number or decimal + "percent" / "per cent" | "five percent" → "5%"; "twelve point five percent" → "12.5%"; "a hundred percent" → "100%" |
| Decimal | Number + "point" + one or more single digits (zero–nine, "oh") | "three point five" → "3.5"; "zero point two" → "0.2"; "ten point oh five" → "10.05" |
| Scale | Number up to 999 or a decimal + million / billion / trillion | "five million" → "5 million"; "two point five billion" → "2.5 billion" |
| Ordinal | Value 10 and up | "tenth" → "10th"; "twenty first" → "21st"; "one hundredth" → "100th" |
| Digit run | Three or more single digits in a row (zero–nine; "oh" only between digits) | "five five five one two three four" → "5551234"; "four two seven nine" → "4279" |
| Count | Value 10 and up; commas from 1,000 | "ten minutes" → "10 minutes"; "twenty five" / "twenty-five" → "25"; "twelve hundred" → "1,200"; "three thousand five hundred and twenty" → "3,520" |

Always digits, at any size: times, dates, years, money, percent, decimals, scale numbers, digit
runs. Outside a year context, year-like words follow the other rows: "two thousand eight" →
"2,008", and "twenty twenty six" stays as words (two phrases that don't combine, section 2).
A number at the start of a sentence converts too ("Twenty five people came." → "25 people
came.").

## 2. Left as words

| Case | Examples |
|---|---|
| Counts and ordinals one to nine | "three boxes" =; "the one that" =; "one on one" =; "second place" =; "at first" = |
| "a hundred" / "a thousand" (often idioms), except before "percent" or "dollars" | "a hundred times" =; "a thousand thanks" = |
| Plurals | "hundreds of emails" =; "thousands" = |
| A bare "point" + digit (no number before it) | "at this point five people left" = |
| Two number phrases back to back that don't combine and fit no form | "two thirty" (no time word) =; "twenty twenty" (no year context) = |
| Hyphenated words that aren't numbers | "twenty-something" =; "fifty-fifty" =; "nine-to-five" = |
| Lowercase "may" and "march" as months (both are verbs) | "we may first check" =; "we march ten miles" → "we march 10 miles"; "May first" → "May 1" |
| Hour without minutes, AM/PM or o'clock | "around eight" = (one to nine stay words); "at eleven" → "at 11" (count rule) |
| Two single digits in a row | "one two" = |

A number phrase never spans a comma, sentence punctuation (".", "!", "?", ";", ":") or a line
break, except the comma between a date and its year. Tokens that already hold digits or other
characters are not number words. Matching ignores case ("Twenty", "TWENTY").

## 3. Architecture

- **`NumberNormalizer`** (new, `Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift`):
  `static func normalize(_ text: String, style: Style) -> String`.
  - `Style.prose`: sections 1 and 2. Used by the rules.
  - `Style.values`: every number becomes digits, one to nine and "first" to "ninth" included,
    and "a hundred" too. The guard alone uses it; its output is never shown.
  - Plain Swift over tokens (words with their surrounding spaces and punctuation), no regex over
    number phrases. Each form looks ahead a bounded number of tokens, so the work grows in step
    with the text length and nothing can backtrack.
  - Output is a fixed point: digits never match again, and every output form is left alone
    ("6:45 p.m.", "December 18", "$5", "5 million").
- **`RuleCleaner.pass`** calls `NumberNormalizer.normalize(_, style: .prose)` after
  `replaceSpokenLineBreaks` and before `fixSpacing`, so fillers are gone first ("twenty um five"
  → "twenty five" → "25"). Part of "Clean Up Text"; no new toggle. The rules contract changes
  from "never touches numbers" to "never changes a number's value". Rules never turn digits into
  words.
- **`CleanupGuard.verdict`** runs `NumberNormalizer.normalize(_, style: .values)` on both texts
  before all checks. "five" and "5" are the same number; "five" and "6" are not. A digit
  ordinal with a comma at a sentence start ("1st,") counts as a list opener, like "First,".
  - Both sides of the guard are already rules output, so in practice only one-to-nine numbers
    can differ. If the model writes "3 boxes" for "three boxes", the guard accepts it; that
    style drift is not undone.

## 4. Testing

- `NumberNormalizerTests`: one parameterized test per form in section 1 and per case in section
  2, plus `Style.values` cases.
- `RuleCleanerTests`: integration (fillers inside numbers, capitals after a number, d09 and d02
  as whole sentences).
- `CleanupGuardTests`: "five" vs "5" accepted; "five" vs "6" rejected; "six forty five PM" vs
  "6:45 p.m." accepted; "twenty five" vs "26" rejected; "First," vs "1st," as an opener.
- `RuleCleanerFuzzTests`: vocabulary gains number words (one–twenty, thirty, forty five,
  hundred, thousand, million), "a", "and", "point", "oh", "percent", "dollars", "cents", "pm",
  "PM", "o'clock", "at", "in", months, hyphenated compounds. A second fuzz checks
  `NumberNormalizer` alone for idempotence in both styles.
- `RuleCleanerPerformanceTests`: 2,000 number words in a row, long digit runs, long "and"
  chains, alternating number and time words; each under 100 ms.
- Re-run `zclack-spike cleanup --rules-only` and show d09, d02, d12, d24 and the rambling samples
  with numbers.

## 5. Docs

- New ADR-011 "Spoken numbers as digits" in `DECISIONS.md`; ADR-010's "never touch numbers"
  lines point to it.
- Spec `docs/records/specs/2026-11-29-app-design.md` §4.3 item 1 and item 3 updated.
- Plan in `docs/records/plans/2026-12-01-spoken-numbers.md`.
