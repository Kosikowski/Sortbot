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

    @Test("A stored prefix cannot climb out of the folder either")
    func prefixTraversalIsDropped() {
        #expect(rule("Images").destinationDirectory(for: candidate, prefix: "../Up") == "Up/Images")
    }

    @Test("A dated rule with no date to go on files into its own folder")
    func datedRuleWithoutADate() {
        let undated = FileCandidate(relativePath: "notes.txt", createdAt: nil, modifiedAt: nil)

        #expect(KindRules.desktopArchive().destinationDirectory(for: undated) == "Desktop Archive")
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

@Suite("TidyRule — storage")
struct TidyRuleStorageTests {
    private let dated = TidyRule(
        id: RuleID("custom.shots"),
        name: "Screenshots",
        destinationSubpath: "Screenshots",
        condition: .nameMatchesGlob("screenshot*"),
        isEnabled: false,
        renameStyle: .sortableDate(field: .created),
        destinationStyle: .dated(field: .created, granularity: .day),
        scope: .folders([FolderID(), FolderID()])
    )

    @Test("A rule survives a round trip with every field it has")
    func roundTrip() throws {
        let data = try JSONEncoder().encode(dated)

        #expect(try JSONDecoder().decode(TidyRule.self, from: data) == dated)
    }

    @Test("A rule saved before dated folders existed still decodes, filing into one folder")
    func decodesRulesWithoutDestinationStyle() throws {
        // Built by encoding a current rule and dropping the new key, so the
        // fixture cannot drift from the real encoding.
        let encoded = try JSONEncoder().encode(dated)
        var fields = try #require(
            try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        fields.removeValue(forKey: "destinationStyle")
        let legacy = try JSONSerialization.data(withJSONObject: fields)

        let rule = try JSONDecoder().decode(TidyRule.self, from: legacy)

        #expect(rule.destinationStyle == .fixed)
        #expect(rule.renameStyle == .sortableDate(field: .created))
        #expect(!rule.isEnabled)
    }

    @Test("A rule saved without a scope applies to every folder")
    func decodesRulesWithoutScope() throws {
        let encoded = try JSONEncoder().encode(dated)
        var fields = try #require(
            try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        fields.removeValue(forKey: "scope")
        let legacy = try JSONSerialization.data(withJSONObject: fields)

        let rule = try JSONDecoder().decode(TidyRule.self, from: legacy)

        #expect(rule.scope == .allFolders)
        #expect(rule.destinationStyle == dated.destinationStyle)
    }

    @Test(
        "Every scope survives a round trip, an empty one included",
        arguments: [
            RuleScope.allFolders,
            .folders([]),
            .folders([FolderID()]),
            .folders([FolderID(), FolderID(), FolderID()])
        ]
    )
    func scopeRoundTrip(scope: RuleScope) throws {
        var rule = dated
        rule.scope = scope

        let decoded = try JSONDecoder().decode(TidyRule.self, from: JSONEncoder().encode(rule))

        #expect(decoded.scope == scope)
    }

    @Test("A new rule applies to every folder unless told otherwise")
    func newRulesApplyEverywhere() {
        let rule = TidyRule(
            id: RuleID("custom.new"),
            name: "New",
            destinationSubpath: "New",
            condition: .pathExtensionIn(["pdf"])
        )

        #expect(rule.scope == .allFolders)
    }
}
