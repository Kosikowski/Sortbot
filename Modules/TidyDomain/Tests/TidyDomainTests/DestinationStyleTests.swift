import Foundation
import Testing
@testable import TidyDomain

@Suite("DestinationStyle")
struct DestinationStyleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func file(_ name: String) -> FileCandidate {
        FileCandidate(
            relativePath: name,
            createdAt: Date(timeIntervalSince1970: 1_788_000_000),
            modifiedAt: Date(timeIntervalSince1970: 1_788_000_000)
        )
    }

    @Test("A fixed destination adds no subfolder")
    func fixedAddsNothing() {
        #expect(DestinationStyle.fixed.subfolder(for: file("a.png"), calendar: calendar) == nil)
    }

    @Test(
        "A dated destination groups at the granularity asked for",
        arguments: [
            (DateGranularity.year, "2026"),
            (.month, "2026-08"),
            (.day, "2026-08-29")
        ]
    )
    func datedGranularity(granularity: DateGranularity, expected: String) {
        let style = DestinationStyle.dated(field: .modified, granularity: granularity)

        #expect(style.subfolder(for: file("a.png"), calendar: calendar) == expected)
    }

    @Test("A file with no date gets no dated folder rather than a wrong one")
    func missingDate() {
        let undated = FileCandidate(relativePath: "a.png", createdAt: nil, modifiedAt: nil)
        let style = DestinationStyle.dated(field: .modified, granularity: .month)

        #expect(style.subfolder(for: undated, calendar: calendar) == nil)
    }

    @Test("A rule's directory combines the prefix, its folder and the dated part")
    func ruleDestinationDirectory() {
        let rule = BuiltInCategories.desktopArchive()

        let directory = rule.destinationDirectory(
            for: file("a.png"),
            prefix: "Tidied",
            calendar: calendar
        )

        #expect(directory == "Tidied/Desktop Archive/2026-08")
    }

    @Test("The archive sweep takes everything, whatever kind it is")
    func archiveSweepMatchesAnything() {
        let rule = BuiltInCategories.desktopArchive()

        #expect(rule.matches(file("a.png"), now: Fixture.now))
        #expect(rule.matches(file("notes.txt"), now: Fixture.now))
        #expect(rule.matches(file("mystery.xyzzy"), now: Fixture.now))
    }

    @Test("The sweep is not one of the default categories")
    func notEnabledByDefault() {
        // Sweeping and sorting are different intentions; the user picks.
        #expect(!BuiltInCategories.defaultRules.contains { $0.id == RuleID("builtin.desktoparchive") })
    }
}

@Suite("TidyPlanner — dated destinations")
struct TidyPlannerDatedDestinationTests {
    private let planner = TidyPlanner()

    private var archiveRules: RuleSet {
        RuleSet(custom: [BuiltInCategories.desktopArchive()], builtIn: [])
    }

    private func file(_ name: String) -> FileCandidate {
        FileCandidate(
            relativePath: name,
            createdAt: Date(timeIntervalSince1970: 1_788_000_000),
            modifiedAt: Date(timeIntervalSince1970: 1_788_000_000)
        )
    }

    @Test("Swept files land in a folder named for their month")
    func sweepsIntoDatedFolder() throws {
        let plan = planner.makePlan(
            candidates: [file("notes.txt")],
            rules: archiveRules,
            now: Fixture.now
        )

        let entry = try #require(plan.allEntries.first)
        #expect(entry.destinationDirectory.hasPrefix("Desktop Archive/"))
        #expect(entry.destinationRelativePath.hasSuffix("notes.txt"))
    }

    @Test("The directories to inventory are worked out before planning")
    func reportsItsDestinationDirectories() {
        let directories = planner.destinationDirectories(
            candidates: [file("a.png"), file("b.txt")],
            rules: archiveRules,
            now: Fixture.now
        )

        // Both files share a month, so one folder covers them.
        #expect(directories.count == 1)
        #expect(directories[0].hasPrefix("Desktop Archive/"))
    }

    @Test("A clash inside a dated folder is still caught")
    func conflictsInsideDatedFolders() throws {
        let candidate = file("notes.txt")
        let directory = BuiltInCategories.desktopArchive().destinationDirectory(for: candidate)

        let plan = planner.makePlan(
            candidates: [candidate],
            rules: archiveRules,
            inventory: DestinationInventory(namesByDirectory: [directory: ["notes.txt"]]),
            now: Fixture.now
        )

        let entry = try #require(plan.allEntries.first)
        #expect(entry.conflict == .existingFile)
        #expect(entry.resolvedName == "notes 2.txt")
    }

    @Test("Files from different months are archived separately")
    func separatesByMonth() {
        let august = FileCandidate(
            relativePath: "august.txt",
            createdAt: Date(timeIntervalSince1970: 1_788_000_000),
            modifiedAt: Date(timeIntervalSince1970: 1_788_000_000)
        )
        let october = FileCandidate(
            relativePath: "october.txt",
            createdAt: Date(timeIntervalSince1970: 1_793_000_000),
            modifiedAt: Date(timeIntervalSince1970: 1_793_000_000)
        )

        let directories = planner.destinationDirectories(
            candidates: [august, october],
            rules: archiveRules,
            now: Fixture.now
        )

        #expect(directories.count == 2)
    }
}
