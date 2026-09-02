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
