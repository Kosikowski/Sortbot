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
    /// answers a different question: three examples are deliberately beyond
    /// what the editor can hold, and they still demonstrate their clause in the
    /// rule list.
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
        case .hasTag: [.hasTag]
        // No clause offers these, which is why the rules using them have no
        // Edit button.
        case .nameMatchesGlob, .isPackage: []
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

    /// Documentation nobody can open teaches less. The three that cannot be
    /// opened are deliberate and named; everything else has to round-trip.
    @Test("Every example the editor can hold opens in it")
    func editableExamplesOpen() {
        let beyondTheBuilder: Set<RuleID> = [
            ExampleRules.cameraImports.id,     // a glob
            ExampleRules.datedScreenshots.id,  // nested .any, and a dated destination
            ExampleRules.largeFiles.id         // not a whole number of megabytes
        ]

        for rule in ExampleRules.all where !beyondTheBuilder.contains(rule.id) {
            #expect(
                RuleRoundTrip.editableDrafts(for: rule) != nil,
                "\(rule.id.rawValue) should be editable, or be named as one that is not"
            )
        }
    }

    @Test("The three that cannot be held are still refused rather than approximated")
    func inexpressibleExamplesAreRefused() {
        for rule in [
            ExampleRules.cameraImports,
            ExampleRules.datedScreenshots,
            ExampleRules.largeFiles
        ] {
            #expect(RuleRoundTrip.editableDrafts(for: rule) == nil)
        }
    }

    /// They ship off, so taking one up is a decision. An example that arrived
    /// switched on would be the app filing files nobody asked it to.
    @Test("Every example still ships switched off")
    func examplesShipOff() {
        #expect(ExampleRules.all.allSatisfy { !$0.isEnabled })
    }
}
