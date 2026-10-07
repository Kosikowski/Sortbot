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

/// The directories are worked out once, when the entries are set, rather than
/// on every read. What has to hold is that they never fall out of step with
/// the entries: through another rule's files joining the group, through every
/// change the plan makes in place, and through a round trip to disk.
@Suite("PlanGroup — its directories stay in step with its files")
struct PlanGroupDirectoriesTests {
    private func entry(_ name: String, in directory: String, rule: RuleID = RuleID("custom.a")) -> PlanEntry {
        PlanEntry(
            candidate: Fixture.file(name),
            ruleID: rule,
            destinationDirectory: directory,
            intendedName: name,
            numberedName: "2 \(name)",
            conflict: .existingFile
        )
    }

    @Test("Another rule's files add their folders after the group's own, once each")
    func absorbAddsNewDirectoriesInOrder() {
        var group = PlanGroup(ruleID: RuleID("custom.a"), title: "A", entries: [
            entry("a.png", in: "Shots/2026-09"),
            entry("b.png", in: "Shots/2026-08")
        ])
        group.absorb(ruleID: RuleID("custom.b"), name: "B", entries: [
            entry("c.png", in: "Shots/2026-08", rule: RuleID("custom.b")),
            entry("d.png", in: "Shots/2026-07", rule: RuleID("custom.b"))
        ])

        #expect(group.destinationDirectories == ["Shots/2026-09", "Shots/2026-08", "Shots/2026-07"])
        #expect(group.destinationDirectory == nil)
    }

    @Test("Files joining a one-folder group into the same folder keep its one folder")
    func absorbIntoTheSameFolder() {
        var group = PlanGroup(ruleID: RuleID("custom.a"), title: "A", entries: [entry("a.pdf", in: "PDFs")])
        group.absorb(ruleID: RuleID("custom.b"), name: "B", entries: [
            entry("b.pdf", in: "PDFs", rule: RuleID("custom.b"))
        ])

        #expect(group.destinationDirectory == "PDFs")
    }

    @Test("A group made empty of files names no folder, and one with files names theirs")
    func emptyAndThenFilled() {
        var group = PlanGroup(ruleID: RuleID("custom.a"), title: "A", entries: [])
        #expect(group.destinationDirectory == nil)

        group.absorb(ruleID: RuleID("custom.b"), name: "B", entries: [entry("a.pdf", in: "PDFs")])
        #expect(group.destinationDirectory == "PDFs")
    }

    /// Ticking a file and settling its clash are the only changes the plan
    /// makes to a group after it is made, and neither moves a file's folder.
    @Test("Unticking, ticking a whole group and settling clashes leave the folders as they were")
    func planChangesLeaveTheDirectories() throws {
        var plan = TidyPlan(groups: [PlanGroup(ruleID: RuleID("custom.a"), title: "A", entries: [
            entry("a.png", in: "Shots/2026-09"),
            entry("b.png", in: "Shots/2026-08")
        ])])
        let before = try #require(plan.groups.first?.destinationDirectories)

        plan.setSelected(false, entryID: "a.png")
        plan.setSelected(false, groupID: RuleID("custom.a"))
        plan.setResolution(.replace, entryID: "b.png")
        plan.setResolution(.skip, entryID: "a.png")

        #expect(plan.groups.first?.destinationDirectories == before)
        #expect(plan.groups.first?.destinationDirectories == ["Shots/2026-09", "Shots/2026-08"])
    }

    @Test("A group read back from disk works its folders out again, and its form gains no key")
    func codedFormIsUnchanged() throws {
        var group = PlanGroup(ruleID: RuleID("custom.a"), title: "A", entries: [entry("a.png", in: "Images")])
        group.absorb(ruleID: RuleID("custom.b"), name: "B", entries: [
            entry("b.png", in: "Photos", rule: RuleID("custom.b"))
        ])

        let data = try JSONEncoder().encode(group)
        let decoded = try JSONDecoder().decode(PlanGroup.self, from: data)
        let keys = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]).keys

        #expect(decoded == group)
        #expect(decoded.destinationDirectories == ["Images", "Photos"])
        #expect(Set(keys) == ["ruleID", "ruleIDs", "title", "entries", "ruleNames", "namesByRule"])
    }

    /// Every row of a group asks for its folder. When that walked the group, a
    /// group of 5,000 files took 25 million steps to draw once; read from what
    /// was worked out when the group was made, it is one step a row.
    @Test("Asking a large group for its folder once per file takes no time")
    func largeGroupAnswersAtOnce() {
        let entries = (0 ..< 5_000).map { entry("IMG_\($0).HEIC", in: "Images") }
        let group = PlanGroup(ruleID: RuleID("custom.a"), title: "A", entries: entries)

        let clock = ContinuousClock()
        var named = 0
        let elapsed = clock.measure {
            for _ in group.entries where group.destinationDirectory != nil {
                named += 1
            }
        }

        #expect(named == 5_000)
        // Generous, for a debug build on a busy machine: walking the group per
        // file took seconds here.
        #expect(elapsed < .milliseconds(500), "took \(elapsed)")
    }
}
