import Foundation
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

    @Test("A kind switched off in the list stays off, whatever else the set carries")
    func disabledCopyShadowsTheFixedOne() {
        var images = KindRules.editableRules.first { $0.id == KindRules.images.id }!
        images.isEnabled = false
        let set = RuleSet(custom: [images], builtIn: KindRules.defaultRules)

        #expect(!set.resolutionOrder.contains { $0.id == KindRules.images.id })
    }

    @Test("The shipped list is the examples, then the sixteen kinds, then Large files")
    func shippedOrder() {
        let ids = ShippedRules.all.map(\.id)
        let kinds = KindRules.defaultRules.map(\.id)

        #expect(ids.last == ExampleRules.largeFiles.id)
        #expect(Array(ids.dropLast().suffix(kinds.count)) == kinds)
        #expect(Set(ids).count == ids.count)
    }

    @Test("The kinds the list starts with are ordinary, editable rules")
    func shippedKindsAreEditable() {
        #expect(KindRules.editableRules.allSatisfy { !$0.isBuiltIn && $0.isEnabled })
        #expect(
            KindRules.editableRules.map(\.condition)
                == KindRules.defaultRules.map(\.condition)
        )
    }

    @Test("Planned with the shipped list, a .psd still goes to Design")
    func shippedListKeepsTheOrderThatMatters() {
        let set = RuleSet(custom: ShippedRules.all, builtIn: [])
        let psd = Fixture.file("mockup.psd", type: Fixture.UTI.photoshop)
        #expect(set.firstMatch(for: psd, now: Fixture.now)?.id == KindRules.design.id)
    }

    @Test("Of two rules in the list that fit, the higher one wins")
    func higherListRuleWins() {
        let set = RuleSet(
            custom: [
                rule("upper", destination: "Upper", condition: .pathExtensionIn(["pdf"])),
                rule("lower", destination: "Lower", condition: .pathExtensionIn(["pdf"]))
            ]
        )
        let file = Fixture.file("a.pdf", type: Fixture.UTI.pdf)
        #expect(set.firstMatch(for: file, now: Fixture.now)?.id == RuleID("upper"))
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
            builtIn: KindRules.defaultRules.map {
                var rule = $0
                rule.isEnabled = false
                return rule
            }
        )
        #expect(set.firstMatch(for: Fixture.file("a.png", type: Fixture.UTI.png), now: Fixture.now) == nil)
    }

    @Test("Resolution order is the list, then built-in")
    func resolutionOrder() {
        let set = RuleSet(
            custom: [
                rule("c1", destination: "C1", condition: .isPackage),
                rule("c2", destination: "C2", condition: .isPackage)
            ],
            builtIn: [rule("b", destination: "B", condition: .isPackage)]
        )
        #expect(set.resolutionOrder.map(\.id.rawValue) == ["c1", "c2", "b"])
    }

    @Test("The default rule set is the built-in categories")
    func defaultSet() {
        #expect(RuleSet().resolutionOrder.count == KindRules.defaultRules.count)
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
            custom: [rule("dup", destination: "Listed")],
            builtIn: [rule("dup", destination: "Fixed")]
        )

        #expect(set.resolutionOrder.map(\.destinationSubpath) == ["Listed"])
    }

    /// Switched off is a decision too. With the kinds living in the user's
    /// list, a disabled copy that let a lower one of the same id through would
    /// switch a kind back on that the user had turned off.
    @Test("A disabled rule shadows a lower one sharing its id")
    func disabledRulesShadow() {
        let set = RuleSet(
            custom: [
                rule("dup", destination: "Off", enabled: false),
                rule("dup", destination: "On")
            ],
            builtIn: []
        )

        #expect(set.resolutionOrder.isEmpty)
        #expect(set.duplicateRuleIDs == [RuleID("dup")])
    }

    @Test("A duplicated id is named rather than silently absorbed")
    func duplicatesAreReported() {
        let set = RuleSet(
            custom: [
                rule("b", destination: "B"),
                rule("b", destination: "B again"),
                rule("a", destination: "A")
            ],
            builtIn: [rule("a", destination: "A again")]
        )

        #expect(set.duplicateRuleIDs == [RuleID("a"), RuleID("b")])
    }

    @Test("A rule switched off in the list keeps the fixed one of its id off")
    func disabledListRuleShadowsAcrossLayers() {
        let set = RuleSet(
            custom: [rule("dup", destination: "Listed", enabled: false)],
            builtIn: [rule("dup", destination: "Fixed")]
        )

        #expect(set.resolutionOrder.isEmpty)
        #expect(set.firstMatch(for: Fixture.file("a.pdf"), now: Fixture.now) == nil)
    }

    @Test("An id carried three times is reported once")
    func tripledIDIsReportedOnce() {
        let set = RuleSet(
            custom: [rule("dup", destination: "A"), rule("dup", destination: "B")],
            builtIn: [rule("dup", destination: "C")]
        )

        #expect(set.duplicateRuleIDs == [RuleID("dup")])
    }

    @Test("An empty set claims nothing")
    func emptySet() {
        let set = RuleSet(builtIn: [])

        #expect(set.resolutionOrder.isEmpty)
        #expect(set.firstMatch(for: Fixture.file("a.pdf"), now: Fixture.now) == nil)
    }

    @Test("A rule set survives a round trip through storage, layers, order and scopes intact")
    func codableRoundTrip() throws {
        var scoped = ShippedRules.all
        scoped[0].scope = .folders([FolderID(), FolderID()])
        scoped[1].scope = .folders([])
        let set = RuleSet(
            custom: [KindRules.desktopArchive()] + scoped,
            builtIn: KindRules.defaultRules
        )

        let data = try JSONEncoder().encode(set)

        #expect(try JSONDecoder().decode(RuleSet.self, from: data) == set)
    }

    @Test("A well-formed set has nothing to report")
    func wellFormedSetIsQuiet() {
        #expect(RuleSet().duplicateRuleIDs.isEmpty)
        #expect(
            RuleSet(custom: [rule("a", destination: "A")], builtIn: []).duplicateRuleIDs.isEmpty
        )
    }
}
