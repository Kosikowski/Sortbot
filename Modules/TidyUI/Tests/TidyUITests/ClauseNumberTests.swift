import Foundation
import Testing
@testable import TidyUI

/// What a clause's number field reads, keystroke by keystroke.
@Suite("Reading the number typed into a clause")
struct ClauseNumberTests {
    private static let english = Locale(identifier: "en_GB")
    private static let polish = Locale(identifier: "pl_PL")

    @Test(
        "Whole numbers are read as typed, space around them or not",
        arguments: [("30", 30), (" 45 ", 45), ("0", 0), ("007", 7), ("+5", 5), ("-3", -3)]
    )
    func readsWholeNumbers(typed: String, expected: Int) {
        #expect(RuleConditionDraft.number(from: typed, locale: Self.english) == expected)
    }

    @Test(
        "Thousands grouped as the locale writes them, or with a space, are one number",
        arguments: [
            ("1,000", english, 1_000), ("12,345,678", english, 12_345_678), ("1 000", english, 1_000),
            ("1\u{00A0}000", polish, 1_000), ("1\u{202F}000", polish, 1_000), ("1 000 000", polish, 1_000_000)
        ]
    )
    func readsGroupedThousands(typed: String, locale: Locale, expected: Int) {
        #expect(RuleConditionDraft.number(from: typed, locale: locale) == expected)
    }

    /// Each of these, read leniently, would be some number nobody typed.
    @Test(
        "Text that is not a whole number is read as none",
        arguments: [
            ("", english), ("   ", english), ("abc", english), ("12abc", english), ("1.5", english),
            ("1,5", english), ("1,00", english), ("1,0000", english), (",100", english), ("100,", english),
            ("1,000", polish), ("1,5", polish), ("4 5 6", english), ("٣٠", english),
            ("99999999999999999999", english)
        ]
    )
    func refusesWhatIsNotANumber(typed: String, locale: Locale) {
        #expect(RuleConditionDraft.number(from: typed, locale: locale) == nil)
    }
}
