import Foundation
import Testing
import TidyDomain
@testable import TidyUI

/// The example rules are the sentence builder's documentation: a person opens
/// one, sees the shape of a clause, and copies it. That only holds while there
/// is an example for every clause on offer — and it stopped holding silently
/// once, when four clauses were added to the builder and no example followed.
@Suite("The examples demonstrate the builder")
struct ExampleRuleCoverageTests {
    /// The builder clauses a condition tree uses.
    ///
    /// Read from the condition rather than through `RuleRoundTrip`, which
    /// answers a different question — whether the editor can open a rule, not
    /// which clauses it shows.
    private func kinds(in condition: FileCondition) -> Set<RuleConditionDraft.Kind> {
        switch condition {
        case .conformsToType: [.fileKind]
        case .pathExtensionIn: [.fileExtension]
        case .nameContains: [.nameContains]
        case .nameBeginsWith: [.nameBeginsWith]
        case .nameEndsWith: [.nameEndsWith]
        case .olderThan: [.olderThan]
        case .newerThan: [.newerThan]
        case .largerThan: [.largerThan]
        case .smallerThan: [.smallerThan]
        case .narrowerThan: [.narrowerThan]
        case .widerThan: [.widerThan]
        case .shorterThan: [.shorterThan]
        case .tallerThan: [.tallerThan]
        case .hasTag: [.hasTag]
        case .nameMatchesGlob: [.nameMatches]
        // No clause offers this.
        case .isPackage: []
        case let .all(conditions), let .any(conditions):
            conditions.reduce(into: []) { $0.formUnion(kinds(in: $1)) }
        case let .not(condition): kinds(in: condition)
        }
    }

    private var demonstrated: Set<RuleConditionDraft.Kind> {
        ExampleRules.all.reduce(into: []) { $0.formUnion(kinds(in: $1.condition)) }
    }

    @Test("Every clause the builder offers appears in at least one example")
    func everyClauseIsDemonstrated() {
        let missing = Set(RuleConditionDraft.Kind.allCases).subtracting(demonstrated)

        #expect(
            missing.isEmpty,
            "no example rule uses: \(missing.map(\.rawValue).sorted().joined(separator: ", "))"
        )
    }

    /// Documentation nobody can open teaches less, so none of it is closed.
    @Test("Every example opens in the editor")
    func everyExampleOpens() {
        for rule in ExampleRules.all {
            #expect(
                RuleRoundTrip.editableDrafts(for: rule) != nil,
                "\(rule.id.rawValue) should open in the editor"
            )
        }
    }

    /// They ship off, so taking one up is a decision. An example that arrived
    /// switched on would be the app filing files nobody asked it to.
    @Test("Every example still ships switched off")
    func examplesShipOff() {
        #expect(ExampleRules.all.allSatisfy { !$0.isEnabled })
    }
}
