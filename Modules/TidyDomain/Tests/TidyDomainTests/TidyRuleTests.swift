import Foundation
import Testing
@testable import TidyDomain

@Suite("TidyRule — where a rule sends a file")
struct TidyRuleDestinationTests {
    private func rule(_ destinationSubpath: String) -> TidyRule {
        TidyRule(
            id: RuleID("custom.rule"),
            name: "Rule",
            destinationSubpath: destinationSubpath,
            condition: .all([])
        )
    }

    private let candidate = Fixture.file("Report.pdf")

    @Test("No destination means the file stays where it is")
    func emptyDestinationKeepsTheFileWhereItIs() {
        // Which is only worth doing alongside a renaming style — the rule then
        // renames in place — and is asserted end to end in the planner tests.
        #expect(rule("").destinationDirectory(for: candidate) == "")
    }

    @Test("A destination prefix still applies to a rule that moves nothing")
    func emptyDestinationUnderAPrefix() {
        #expect(rule("").destinationDirectory(for: candidate, prefix: "Tidied") == "Tidied")
    }

    @Test("A stored subpath cannot climb out of the folder being tidied")
    func traversalIsDropped() {
        #expect(rule("../Elsewhere").destinationDirectory(for: candidate) == "Elsewhere")
        #expect(rule("..").destinationDirectory(for: candidate) == "")
        #expect(rule("Finance/../../etc").destinationDirectory(for: candidate) == "Finance/etc")
    }

    @Test("Whitespace around a folder name is not part of the name")
    func componentsAreTrimmed() {
        #expect(
            rule("Finance / Invoices").destinationDirectory(for: candidate) == "Finance/Invoices"
        )
        #expect(rule("  Finance  ").destinationDirectory(for: candidate) == "Finance")
    }

    @Test("An ordinary destination is left exactly as it is")
    func ordinaryDestinationsSurvive() {
        #expect(rule("v1.2 Archive").destinationDirectory(for: candidate) == "v1.2 Archive")
        #expect(
            rule("Finance/Invoices").destinationDirectory(for: candidate, prefix: "Tidied")
                == "Tidied/Finance/Invoices"
        )
    }
}
