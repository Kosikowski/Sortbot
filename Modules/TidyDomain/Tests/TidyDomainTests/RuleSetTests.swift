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
