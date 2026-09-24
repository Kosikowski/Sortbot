import Foundation
import Testing
@testable import TidyDomain

@Suite("FileCondition")
struct FileConditionTests {
    @Test("Type conformance matches the identifier itself and its chain")
    func conformsToType() {
        let file = Fixture.file("a.png", type: Fixture.UTI.png)
        #expect(FileCondition.conformsToType("public.png").evaluate(file, now: Fixture.now))
        #expect(FileCondition.conformsToType("public.image").evaluate(file, now: Fixture.now))
        #expect(!FileCondition.conformsToType("public.movie").evaluate(file, now: Fixture.now))
    }

    @Test("A file with no resolved type never matches a type condition")
    func conformsWithoutType() {
        let file = Fixture.file("a.bin", type: nil)
        #expect(!FileCondition.conformsToType("public.data").evaluate(file, now: Fixture.now))
    }

    @Test("Extension matching is case-insensitive and ignores extensionless files")
    func pathExtensionIn() {
        let condition = FileCondition.pathExtensionIn(["png", "jpg"])
        #expect(condition.evaluate(Fixture.file("a.PNG"), now: Fixture.now))
        #expect(condition.evaluate(Fixture.file("a.png"), now: Fixture.now))
        #expect(!condition.evaluate(Fixture.file("README"), now: Fixture.now))
        #expect(!FileCondition.pathExtensionIn([]).evaluate(Fixture.file("a.png"), now: Fixture.now))
    }

    @Test("Name contains ignores case and rejects an empty needle")
    func nameContains() {
        let file = Fixture.file("Invoice-2026.pdf")
        #expect(FileCondition.nameContains("invoice").evaluate(file, now: Fixture.now))
        #expect(FileCondition.nameContains("2026").evaluate(file, now: Fixture.now))
        #expect(!FileCondition.nameContains("receipt").evaluate(file, now: Fixture.now))
        #expect(!FileCondition.nameContains("").evaluate(file, now: Fixture.now))
    }

    @Test("Name matching applies to the file name, not the whole path")
    func nameMatchesGlob() {
        let file = Fixture.file("deep/nested/report.pdf")
        #expect(FileCondition.nameMatchesGlob("report.*").evaluate(file, now: Fixture.now))
        #expect(!FileCondition.nameMatchesGlob("deep*").evaluate(file, now: Fixture.now))
    }

    @Test("Older-than compares against the chosen date field")
    func olderThan() {
        let file = Fixture.file("a.txt", created: Fixture.daysAgo(40), modified: Fixture.daysAgo(2))
        #expect(FileCondition.olderThan(days: 30, field: .created).evaluate(file, now: Fixture.now))
        #expect(!FileCondition.olderThan(days: 30, field: .modified).evaluate(file, now: Fixture.now))
    }

    @Test("Newer-than is the complement over the same field")
    func newerThan() {
        let file = Fixture.file("a.txt", created: Fixture.daysAgo(2))
        #expect(FileCondition.newerThan(days: 30, field: .created).evaluate(file, now: Fixture.now))
        #expect(!FileCondition.newerThan(days: 1, field: .created).evaluate(file, now: Fixture.now))
    }

    @Test("A date condition on a missing date never matches")
    func missingDate() {
        let file = FileCandidate(relativePath: "a.txt", createdAt: nil)
        #expect(!FileCondition.olderThan(days: 1, field: .created).evaluate(file, now: Fixture.now))
        #expect(!FileCondition.newerThan(days: 1, field: .created).evaluate(file, now: Fixture.now))
    }

    @Test("Added-date falls back to the creation date when unavailable")
    func addedFallsBackToCreated() {
        let file = Fixture.file("a.txt", created: Fixture.daysAgo(10), added: nil)
        #expect(FileCondition.olderThan(days: 5, field: .added).evaluate(file, now: Fixture.now))
    }

    @Test("Size conditions are strict comparisons")
    func size() {
        let file = Fixture.file("a.bin", byteSize: 1_000)
        #expect(FileCondition.largerThan(bytes: 999).evaluate(file, now: Fixture.now))
        #expect(!FileCondition.largerThan(bytes: 1_000).evaluate(file, now: Fixture.now))
        #expect(FileCondition.smallerThan(bytes: 1_001).evaluate(file, now: Fixture.now))
        #expect(!FileCondition.smallerThan(bytes: 1_000).evaluate(file, now: Fixture.now))
    }

    @Test("Tag matching ignores case")
    func hasTag() {
        let file = Fixture.file("a.txt", tags: ["Pinned", "Work"])
        #expect(FileCondition.hasTag("pinned").evaluate(file, now: Fixture.now))
        #expect(!FileCondition.hasTag("archive").evaluate(file, now: Fixture.now))
    }

    @Test("Package condition tracks the package flag")
    func isPackage() {
        #expect(FileCondition.isPackage.evaluate(
            Fixture.file("A.app", isPackage: true), now: Fixture.now
        ))
        #expect(!FileCondition.isPackage.evaluate(Fixture.file("a.txt"), now: Fixture.now))
    }

    // MARK: Composition

    @Test("all requires every branch; an empty all is vacuously true")
    func allComposition() {
        let file = Fixture.file("screenshot.png", type: Fixture.UTI.png)
        #expect(FileCondition.all([
            .conformsToType("public.image"),
            .nameMatchesGlob("screenshot*")
        ]).evaluate(file, now: Fixture.now))

        #expect(!FileCondition.all([
            .conformsToType("public.image"),
            .nameMatchesGlob("invoice*")
        ]).evaluate(file, now: Fixture.now))

        #expect(FileCondition.all([]).evaluate(file, now: Fixture.now))
    }

    @Test("any requires one branch; an empty any is false")
    func anyComposition() {
        let file = Fixture.file("notes.md")
        #expect(FileCondition.any([
            .pathExtensionIn(["md"]),
            .pathExtensionIn(["txt"])
        ]).evaluate(file, now: Fixture.now))

        #expect(!FileCondition.any([]).evaluate(file, now: Fixture.now))
    }

    @Test("not inverts its branch")
    func notComposition() {
        let file = Fixture.file("a.png", type: Fixture.UTI.png)
        #expect(FileCondition.not(.conformsToType("public.movie")).evaluate(file, now: Fixture.now))
        #expect(!FileCondition.not(.conformsToType("public.image")).evaluate(file, now: Fixture.now))
    }

    /// Exactly thirty days old is not yet older than thirty days, and still
    /// newer — so the two clauses split every file between them, with no file
    /// both and no file neither.
    @Test(
        "Older-than and newer-than meet exactly at the boundary",
        arguments: [
            (-1.0, false, true),
            (0.0, false, true),
            (1.0, true, false)
        ]
    )
    func ageBoundary(secondsPastThirtyDays: Double, isOlder: Bool, isNewer: Bool) {
        let created = Fixture.daysAgo(30).addingTimeInterval(-secondsPastThirtyDays)
        let file = Fixture.file("a.txt", created: created)

        #expect(FileCondition.olderThan(days: 30, field: .created).evaluate(file, now: Fixture.now) == isOlder)
        #expect(FileCondition.newerThan(days: 30, field: .created).evaluate(file, now: Fixture.now) == isNewer)
    }

    @Test("A file dated in the future counts as new, never as old")
    func futureDateIsNew() {
        let file = Fixture.file("a.txt", modified: Fixture.now.addingTimeInterval(3_600))

        #expect(FileCondition.newerThan(days: 1, field: .modified).evaluate(file, now: Fixture.now))
        #expect(!FileCondition.olderThan(days: 0, field: .modified).evaluate(file, now: Fixture.now))
    }

    @Test("An extension is the last one, and a leading dot is not one")
    func extensionEdges() {
        let gz = FileCondition.pathExtensionIn(["gz"])
        let tar = FileCondition.pathExtensionIn(["tar"])
        let png = FileCondition.pathExtensionIn(["png"])

        #expect(gz.evaluate(Fixture.file("backup.tar.gz"), now: Fixture.now))
        #expect(!tar.evaluate(Fixture.file("backup.tar.gz"), now: Fixture.now))
        #expect(!png.evaluate(Fixture.file(".png"), now: Fixture.now))
    }

    @Test("Characters a pattern language would treat specially are plain text in a name test")
    func nameFragmentsAreLiteral() {
        let copy = Fixture.file("report (1).pdf")

        #expect(FileCondition.nameContains("(1)").evaluate(copy, now: Fixture.now))
        #expect(FileCondition.nameContains(".").evaluate(copy, now: Fixture.now))
        #expect(!FileCondition.nameContains("report.*").evaluate(copy, now: Fixture.now))
        #expect(FileCondition.nameBeginsWith("~$").evaluate(Fixture.file("~$budget.xlsx"), now: Fixture.now))
    }

    @Test("Name tests treat a composed and a decomposed letter as one")
    func nameTestsIgnoreNormalisation() {
        let decomposed = Fixture.file("Cafe\u{301} Menu.pdf")

        #expect(FileCondition.nameContains("caf\u{E9}").evaluate(decomposed, now: Fixture.now))
        #expect(FileCondition.nameBeginsWith("CAF\u{C9}").evaluate(decomposed, now: Fixture.now))
        #expect(FileCondition.nameMatchesGlob("caf\u{E9} *").evaluate(decomposed, now: Fixture.now))
    }

    @Test("A suffix that is the whole name still ends it")
    func suffixCanBeTheWholeName() {
        #expect(FileCondition.nameEndsWith("readme").evaluate(Fixture.file("README"), now: Fixture.now))
        #expect(FileCondition.nameBeginsWith("readme").evaluate(Fixture.file("README"), now: Fixture.now))
    }

    @Test("A file with no tags matches no tag")
    func untaggedFile() {
        #expect(!FileCondition.hasTag("Pinned").evaluate(Fixture.file("a.txt"), now: Fixture.now))
    }

    @Test("Every clause survives a round trip through storage")
    func everyClauseRoundTrips() throws {
        let condition = FileCondition.all([
            .conformsToType("public.image"),
            .pathExtensionIn(["png", "jpg"]),
            .nameContains("invoice"),
            .nameBeginsWith("Scan"),
            .nameEndsWith("-draft"),
            .nameMatchesGlob("IMG_*"),
            .olderThan(days: 90, field: .added),
            .newerThan(days: 7, field: .created),
            .largerThan(bytes: 1_073_741_824),
            .smallerThan(bytes: 1_048_576),
            .hasTag("Review"),
            .isPackage,
            .any([.not(.isPackage), .all([])]),
            .not(.any([]))
        ])

        let data = try JSONEncoder().encode(condition)

        #expect(try JSONDecoder().decode(FileCondition.self, from: data) == condition)
    }

    @Test("Conditions round-trip through Codable so rules can be persisted")
    func codableRoundTrip() throws {
        let condition = FileCondition.all([
            .conformsToType("public.image"),
            .any([.nameContains("invoice"), .olderThan(days: 30, field: .modified)]),
            .not(.isPackage)
        ])
        let data = try JSONEncoder().encode(condition)
        let decoded = try JSONDecoder().decode(FileCondition.self, from: data)
        #expect(decoded == condition)
    }
}

@Suite("Matching the start and the end of a name")
struct NameEdgeConditionTests {
    private func file(_ name: String) -> FileCandidate {
        FileCandidate(relativePath: name)
    }

    @Test("A prefix matches the start and nowhere else")
    func beginsWithMatchesOnlyTheStart() {
        let condition = FileCondition.nameBeginsWith("invoice")

        #expect(condition.evaluate(file("invoice-2025.pdf"), now: .now))
        #expect(!condition.evaluate(file("2025-invoice.pdf"), now: .now))
        #expect(!condition.evaluate(file("inv.pdf"), now: .now))
    }

    @Test("A suffix matches the end and nowhere else")
    func endsWithMatchesOnlyTheEnd() {
        let condition = FileCondition.nameEndsWith("-final.pdf")

        #expect(condition.evaluate(file("contract-final.pdf"), now: .now))
        #expect(!condition.evaluate(file("contract-final.pdf.bak"), now: .now))
    }

    @Test("Both are case-insensitive, like the volume the names live on")
    func caseIsIgnored() {
        #expect(FileCondition.nameBeginsWith("INVOICE").evaluate(file("invoice.pdf"), now: .now))
        #expect(FileCondition.nameEndsWith(".PDF").evaluate(file("invoice.pdf"), now: .now))
    }

    @Test("An empty fragment matches nothing, rather than everything")
    func anEmptyFragmentMatchesNothing() {
        // The same rule the other name conditions follow: a clause with nothing
        // in it would otherwise claim every file in the folder.
        #expect(!FileCondition.nameBeginsWith("").evaluate(file("anything.pdf"), now: .now))
        #expect(!FileCondition.nameEndsWith("").evaluate(file("anything.pdf"), now: .now))
    }

    @Test("The text is taken literally, not read as a pattern")
    func theTextIsNotAGlob() {
        // Compiled into a glob these would match far more than the user meant.
        #expect(FileCondition.nameBeginsWith("report*").evaluate(file("report*2025.pdf"), now: .now))
        #expect(!FileCondition.nameBeginsWith("report*").evaluate(file("report2025.pdf"), now: .now))
    }

    @Test("Both survive a round trip through storage")
    func bothAreCodable() throws {
        let conditions: [FileCondition] = [.nameBeginsWith("invoice"), .nameEndsWith(".pdf")]

        let data = try JSONEncoder().encode(conditions)
        let decoded = try JSONDecoder().decode([FileCondition].self, from: data)

        #expect(decoded == conditions)
    }
}
