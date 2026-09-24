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

    @Test("Filing by date added falls back to the creation date when there is none")
    func addedFallsBackToCreated() {
        let file = FileCandidate(
            relativePath: "a.png",
            createdAt: Fixture.instant("2026-05-10T12:00:00Z"),
            modifiedAt: Fixture.instant("2026-09-10T12:00:00Z"),
            addedAt: nil
        )
        let style = DestinationStyle.dated(field: .added, granularity: .month)

        #expect(style.subfolder(for: file, calendar: Fixture.utc) == "2026-05")
    }

    /// New Year's Eve, half an hour before midnight UTC: already next year in
    /// Warsaw, so every granularity turns over at once.
    @Test(
        "The period is the one the given calendar is in",
        arguments: [
            (DateGranularity.year, "2026", "2027"),
            (.month, "2026-12", "2027-01"),
            (.day, "2026-12-31", "2027-01-01")
        ]
    )
    func periodFollowsTheCalendar(granularity: DateGranularity, inUTC: String, inWarsaw: String) {
        let instant = Fixture.instant("2026-12-31T23:30:00Z")
        let file = FileCandidate(relativePath: "a.png", createdAt: instant, modifiedAt: instant)
        let style = DestinationStyle.dated(field: .modified, granularity: granularity)

        #expect(style.subfolder(for: file, calendar: Fixture.utc) == inUTC)
        #expect(style.subfolder(for: file, calendar: Fixture.warsaw) == inWarsaw)
    }

    @Test("A leap day gets a folder of its own")
    func leapDay() {
        let instant = Fixture.instant("2028-02-29T12:00:00Z")
        let file = FileCandidate(relativePath: "a.png", createdAt: instant, modifiedAt: instant)

        #expect(
            DestinationStyle.dated(field: .modified, granularity: .day)
                .subfolder(for: file, calendar: Fixture.utc) == "2028-02-29"
        )
    }

    @Test(
        "Both styles survive a round trip through storage",
        arguments: [
            DestinationStyle.fixed,
            .dated(field: .added, granularity: .year),
            .dated(field: .modified, granularity: .day)
        ]
    )
    func codableRoundTrip(style: DestinationStyle) throws {
        let data = try JSONEncoder().encode(style)

        #expect(try JSONDecoder().decode(DestinationStyle.self, from: data) == style)
    }

    @Test("A rule's directory combines the prefix, its folder and the dated part")
    func ruleDestinationDirectory() {
        let rule = KindRules.desktopArchive()

        let directory = rule.destinationDirectory(
            for: file("a.png"),
            prefix: "Tidied",
            calendar: calendar
        )

        #expect(directory == "Tidied/Desktop Archive/2026-08")
    }

    @Test("The archive sweep takes everything, whatever kind it is")
    func archiveSweepMatchesAnything() {
        let rule = KindRules.desktopArchive()

        #expect(rule.matches(file("a.png"), now: Fixture.now))
        #expect(rule.matches(file("notes.txt"), now: Fixture.now))
        #expect(rule.matches(file("mystery.xyzzy"), now: Fixture.now))
    }

    @Test("The sweep is not one of the default categories")
    func notEnabledByDefault() {
        // Sweeping and sorting are different intentions; the user picks.
        #expect(!KindRules.defaultRules.contains { $0.id == RuleID("builtin.desktoparchive") })
    }
}

@Suite("TidyPlanner — dated destinations")
struct TidyPlannerDatedDestinationTests {
    private let planner = TidyPlanner()

    private var archiveRules: RuleSet {
        RuleSet(custom: [KindRules.desktopArchive()], builtIn: [])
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
        let directory = KindRules.desktopArchive().destinationDirectory(for: candidate)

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
