import Foundation
import Testing
@testable import TidyDomain

/// An example is the sentence builder's documentation, and documentation
/// that matches nothing teaches the wrong thing. These hold each example
/// whose condition reads a name to the files it is named for.
///
/// The words come from the catalog in the language the tests run in, so the
/// names below are built from them rather than written in English.
@Suite("The examples match the files they are named for")
struct ExampleRulesTests {
    private func word(_ identifier: String) -> String {
        let key = "example.\(identifier).word"
        return Bundle.module.localizedString(forKey: key, value: key, table: nil)
    }

    private func matches(_ rule: TidyRule, _ name: String) -> Bool {
        rule.condition.evaluate(Fixture.file("Inbox/\(name)"), now: Fixture.now)
    }

    @Test("Drafts takes a draft whatever its format")
    func draftsMatchWithAnExtension() {
        let draft = word("drafts")

        #expect(matches(ExampleRules.drafts, "Report\(draft).docx"))
        #expect(matches(ExampleRules.drafts, "Budget 2026\(draft).xlsx"))
        #expect(matches(ExampleRules.drafts, "NOTES\(draft.uppercased()).MD"))
        #expect(matches(ExampleRules.drafts, "Chapter 3\(draft).v2.pages"))
    }

    @Test("Drafts leaves what only looks like a draft")
    func draftsDoNotOvermatch() {
        let draft = word("drafts")

        #expect(!matches(ExampleRules.drafts, "Report.docx"))
        #expect(!matches(ExampleRules.drafts, "Report\(draft)ing.docx"))
        #expect(!matches(ExampleRules.drafts, "\(draft.dropFirst())-report.docx"))
    }

    @Test("Final PDFs takes the signed-off PDF")
    func finalsMatchTheirPDF() {
        let final = word("finals")

        #expect(matches(ExampleRules.finals, "Contract\(final).pdf"))
        #expect(matches(ExampleRules.finals, "ANNUAL REPORT\(final.uppercased()).PDF"))
    }

    @Test("Final PDFs leaves the document the PDF was made from")
    func finalsLeaveTheSource() {
        let final = word("finals")

        #expect(!matches(ExampleRules.finals, "Contract\(final).docx"))
        #expect(!matches(ExampleRules.finals, "Contract\(final)ised.pdf"))
        #expect(!matches(ExampleRules.finals, "Contract.pdf"))
    }

    /// "Ends with" reads the whole name, extension included. The example is
    /// there to show that, so it carries the extension in what it asks for.
    @Test("Final PDFs is the example of a name's tail, extension and all")
    func finalsUseNameEndsWith() {
        guard case let .nameEndsWith(suffix) = ExampleRules.finals.condition else {
            Issue.record("Final PDFs should read the end of the name")
            return
        }
        #expect(suffix.hasSuffix(".pdf"))
    }

    @Test("Both words resolve in both languages")
    func wordsResolve() throws {
        for language in ["en", "pl"] {
            let bundle = try #require(CategoryNameLocalisationTests.bundle(for: language))
            for identifier in ["drafts", "finals"] {
                let key = "example.\(identifier).word"
                let word = bundle.localizedString(forKey: key, value: key, table: nil)
                #expect(word != key, "no \(language) word for \(identifier)")
                // Composed into a pattern: a star or a question mark in a
                // translation would turn the word into a wildcard.
                #expect(!word.contains("*") && !word.contains("?"))
            }
        }
    }
}
