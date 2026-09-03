import Foundation
import Testing
@testable import TidyDomain

/// A group's heading is the preview's only statement of where a category's
/// files go, so what it may claim is worth pinning.
@Suite("PlanGroup — what a heading may claim")
struct PlanGroupDestinationTests {
    private var calendar: Calendar { Fixture.calendar(in: "Europe/Warsaw") }

    private func datedRule(
        _ granularity: DateGranularity = .month
    ) -> TidyRule {
        TidyRule(
            id: RuleID("custom.shots"),
            name: "Screenshots",
            destinationSubpath: "Screenshots",
            condition: .pathExtensionIn(["png"]),
            destinationStyle: .dated(field: .modified, granularity: granularity)
        )
    }

    private func plan(_ candidates: [FileCandidate], rule: TidyRule) -> TidyPlan {
        TidyPlanner().makePlan(
            candidates: candidates,
            rules: RuleSet(custom: [rule], builtIn: []),
            now: Fixture.instant("2026-09-10T12:00:00Z"),
            calendar: calendar
        )
    }

    @Test("An ordinary rule sends every file to one folder, and the group says so")
    func fixedRuleHasOneDestination() throws {
        let rule = TidyRule(
            id: RuleID("custom.images"),
            name: "Images",
            destinationSubpath: "Images",
            condition: .pathExtensionIn(["png"])
        )
        let result = plan(
            [
                Fixture.file("a.png", modified: Fixture.instant("2026-08-10T12:00:00Z")),
                Fixture.file("b.png", modified: Fixture.instant("2026-09-10T12:00:00Z"))
            ],
            rule: rule
        )

        let group = try #require(result.groups.first)
        #expect(group.destinationDirectories == ["Images"])
        #expect(group.destinationDirectory == "Images")
    }

    /// The bug this exists to stop: the heading was built from `entries[0]`, so
    /// a group spanning two months named whichever month happened to be first
    /// and was wrong for every file that did not land in it.
    @Test("A dated rule spanning two months has no single destination to name")
    func datedRuleHasNoSingleDestination() throws {
        let result = plan(
            [
                Fixture.file("a.png", modified: Fixture.instant("2026-09-10T12:00:00Z")),
                Fixture.file("b.png", modified: Fixture.instant("2026-08-10T12:00:00Z"))
            ],
            rule: datedRule()
        )

        let group = try #require(result.groups.first)
        #expect(group.destinationDirectories.count == 2)
        #expect(Set(group.destinationDirectories) == ["Screenshots/2026-09", "Screenshots/2026-08"])
        // Nil rather than the first: a caller that shows one folder has to be
        // made to ask whether there is one.
        #expect(group.destinationDirectory == nil)
    }

    @Test("A dated rule whose files all fall in one period still names it")
    func datedRuleInOnePeriodNamesIt() throws {
        let result = plan(
            [
                Fixture.file("a.png", modified: Fixture.instant("2026-09-10T12:00:00Z")),
                Fixture.file("b.png", modified: Fixture.instant("2026-09-11T12:00:00Z"))
            ],
            rule: datedRule()
        )

        let group = try #require(result.groups.first)
        #expect(group.destinationDirectory == "Screenshots/2026-09")
    }

    @Test("The directories are listed in the order the files appear, without repeats")
    func directoriesAreOrderedAndDistinct() throws {
        let result = plan(
            [
                Fixture.file("a.png", modified: Fixture.instant("2026-07-01T12:00:00Z")),
                Fixture.file("b.png", modified: Fixture.instant("2026-09-01T12:00:00Z")),
                Fixture.file("c.png", modified: Fixture.instant("2026-07-02T12:00:00Z"))
            ],
            rule: datedRule()
        )

        let group = try #require(result.groups.first)
        // Entries are sorted by relative path, so July leads and is not
        // repeated when it comes round again.
        #expect(group.destinationDirectories == ["Screenshots/2026-07", "Screenshots/2026-09"])
    }
}
