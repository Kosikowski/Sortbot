import Testing
@testable import TidyDomain

@Suite("RuleSet")
struct RuleSetTests {
    private func rule(
        _ id: String,
        destination: String,
        condition: FileCondition,
        enabled: Bool = true
    ) -> TidyRule {
        TidyRule(
            id: RuleID(id),
            name: id,
            destinationSubpath: destination,
            condition: condition,
            isEnabled: enabled
        )
    }

    @Test("A user rule outranks the built-in category that would also match")
    func customBeatsBuiltIn() {
        let set = RuleSet(custom: [
            rule("invoices", destination: "Finance", condition: .nameContains("invoice"))
        ])
        let file = Fixture.file("invoice-2026.pdf", type: Fixture.UTI.pdf)
        #expect(set.firstMatch(for: file, now: Fixture.now)?.id == RuleID("invoices"))
    }

    @Test("A rule placed after the built-in ones catches only what they left")
    func afterBuiltInsCatchesLeftovers() {
        var everything = rule("everything", destination: "Leftovers", condition: .nameContains("."))
        everything.placement = .afterBuiltIns
        let set = RuleSet(custom: [everything])

        let pdf = Fixture.file("report.pdf", type: Fixture.UTI.pdf)
        let unknown = Fixture.file("notes.xyz", type: nil)
        #expect(set.firstMatch(for: pdf, now: Fixture.now)?.id == BuiltInCategories.pdfs.id)
        #expect(set.firstMatch(for: unknown, now: Fixture.now)?.id == RuleID("everything"))
    }

    @Test("On each side of the built-in block, a folder's rules come first")
    func folderRulesLeadOnEachSide() {
        var globalAfter = rule("global-after", destination: "G", condition: .nameContains("."))
        globalAfter.placement = .afterBuiltIns
        var localAfter = rule("local-after", destination: "L", condition: .nameContains("."))
        localAfter.placement = .afterBuiltIns
        let set = RuleSet(folderScoped: [localAfter], custom: [globalAfter])

        let unknown = Fixture.file("notes.xyz", type: nil)
        #expect(set.firstMatch(for: unknown, now: Fixture.now)?.id == RuleID("local-after"))
    }

    @Test("A folder-scoped rule outranks a global user rule")
    func folderScopedBeatsCustom() {
        let set = RuleSet(
            folderScoped: [rule("local", destination: "Local", condition: .pathExtensionIn(["pdf"]))],
            custom: [rule("global", destination: "Global", condition: .pathExtensionIn(["pdf"]))]
        )
        let file = Fixture.file("a.pdf", type: Fixture.UTI.pdf)
        #expect(set.firstMatch(for: file, now: Fixture.now)?.id == RuleID("local"))
    }

    @Test("Disabled rules are skipped entirely")
    func disabledRulesSkipped() {
        let set = RuleSet(
            custom: [
                rule("off", destination: "Off", condition: .pathExtensionIn(["pdf"]), enabled: false),
                rule("on", destination: "On", condition: .pathExtensionIn(["pdf"]))
            ],
            builtIn: []
        )
        let file = Fixture.file("a.pdf")
        #expect(set.firstMatch(for: file, now: Fixture.now)?.id == RuleID("on"))
    }

    @Test("Disabling every rule leaves the file unmatched")
    func allDisabled() {
        let set = RuleSet(
            custom: [],
            builtIn: BuiltInCategories.defaultRules.map {
                var rule = $0
                rule.isEnabled = false
                return rule
            }
        )
        #expect(set.firstMatch(for: Fixture.file("a.png", type: Fixture.UTI.png), now: Fixture.now) == nil)
    }

    @Test("Resolution order is folder-scoped, then custom, then built-in")
    func resolutionOrder() {
        let set = RuleSet(
            folderScoped: [rule("f", destination: "F", condition: .isPackage)],
            custom: [rule("c", destination: "C", condition: .isPackage)],
            builtIn: [rule("b", destination: "B", condition: .isPackage)]
        )
        #expect(set.resolutionOrder.map(\.id.rawValue) == ["f", "c", "b"])
    }

    @Test("The default rule set is the built-in categories")
    func defaultSet() {
        #expect(RuleSet().resolutionOrder.count == BuiltInCategories.defaultRules.count)
    }
}

@Suite("RuleSet — one rule per id")
struct RuleSetIdentityTests {
    private func rule(
        _ id: String,
        destination: String,
        enabled: Bool = true
    ) -> TidyRule {
        TidyRule(
            id: RuleID(id),
            name: destination,
            destinationSubpath: destination,
            condition: .pathExtensionIn(["pdf"]),
            isEnabled: enabled
        )
    }

    @Test("Two rules under one id resolve to the higher-priority one")
    func duplicatesResolveToOne() {
        let set = RuleSet(
            custom: [rule("dup", destination: "First"), rule("dup", destination: "Second")],
            builtIn: []
        )

        #expect(set.resolutionOrder.count == 1)
        #expect(set.resolutionOrder.first?.destinationSubpath == "First")
    }

    @Test("A layer shadows the one below it when both answer to an id")
    func layersShadowByIdentity() {
        let set = RuleSet(
            folderScoped: [rule("dup", destination: "Local")],
            custom: [rule("dup", destination: "Global")],
            builtIn: []
        )

        #expect(set.resolutionOrder.map(\.destinationSubpath) == ["Local"])
    }

    @Test("A disabled rule does not shadow the enabled one sharing its id")
    func disabledRulesDoNotShadow() {
        let set = RuleSet(
            custom: [
                rule("dup", destination: "Off", enabled: false),
                rule("dup", destination: "On")
            ],
            builtIn: []
        )

        #expect(set.resolutionOrder.map(\.destinationSubpath) == ["On"])
    }

    @Test("A duplicated id is named rather than silently absorbed")
    func duplicatesAreReported() {
        let set = RuleSet(
            folderScoped: [rule("b", destination: "B")],
            custom: [rule("b", destination: "B again"), rule("a", destination: "A")],
            builtIn: [rule("a", destination: "A again")]
        )

        #expect(set.duplicateRuleIDs == [RuleID("a"), RuleID("b")])
    }

    @Test("A well-formed set has nothing to report")
    func wellFormedSetIsQuiet() {
        #expect(RuleSet().duplicateRuleIDs.isEmpty)
        #expect(
            RuleSet(custom: [rule("a", destination: "A")], builtIn: []).duplicateRuleIDs.isEmpty
        )
    }
}
