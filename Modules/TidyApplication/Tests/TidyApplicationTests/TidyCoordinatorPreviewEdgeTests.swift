import Foundation
import Testing
import TidyApplication
import TidyDomain

private func makeCoordinator(
    scanner: any FolderScanning,
    journal: JournalSpy = JournalSpy()
) -> TidyCoordinator {
    TidyCoordinator(
        scanner: scanner,
        mover: MoverSpy(),
        journal: journal,
        access: AccessSpy(),
        protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
        appVersion: "1.0",
        now: { TestFixture.now }
    )
}

private func imageRule(_ id: String, into subpath: String) -> TidyRule {
    TidyRule(
        id: RuleID(id),
        name: subpath,
        destinationSubpath: subpath,
        condition: .conformsToType("public.image")
    )
}

@Suite("TidyCoordinator — what a preview is made from")
struct PreviewInputTests {
    @Test("A rule set carrying one id twice is planned by the first rule with that id")
    func duplicatedRuleIDsAreResolvedByTheFirst() async throws {
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)])
        )
        let rules = RuleSet(
            custom: [imageRule("user.images", into: "Pictures"), imageRule("user.images", into: "Other")],
            builtIn: []
        )
        #expect(rules.duplicateRuleIDs == [RuleID("user.images")])

        let plan = try await coordinator.preview(folder: TestFixture.folder(), rules: rules)

        // Filed once, under the first; never twice under both.
        #expect(plan.movingEntries.map(\.destinationRelativePath) == ["Pictures/a.png"])
    }

    @Test("What neither the folder nor the destination would give up is said above the plan")
    func unreadableItemsFromBothListingsAreReported() async throws {
        let scanner = ScriptableScanner(candidates: [TestFixture.file("a.png", type: TestFixture.png)])
        scanner.unreadable = ["Locked.pdf"]
        scanner.inventoryUnreadable = ["Images"]
        let coordinator = makeCoordinator(scanner: scanner)

        let plan = try await coordinator.preview(folder: TestFixture.folder(), rules: RuleSet())

        #expect(plan.cautions == [.couldNotReadEverything(names: ["Locked.pdf", "Images"])])
        #expect(plan.movingCount == 1)
    }

    @Test("A folder read in full carries no caution about what it could not read")
    func fullyReadFolderCarriesNoCaution() async throws {
        let coordinator = makeCoordinator(
            scanner: ScriptableScanner(candidates: [TestFixture.file("a.png", type: TestFixture.png)])
        )

        let plan = try await coordinator.preview(folder: TestFixture.folder(), rules: RuleSet())

        #expect(plan.cautions.isEmpty)
    }

    @Test("An accepted suggestion decides where the file goes, and that folder is the one listed")
    func acceptedSuggestionReachesBothPlanningPasses() async throws {
        let scanner = ScriptableScanner(candidates: [TestFixture.file("scan.pdf", type: TestFixture.pdf)])
        let coordinator = makeCoordinator(scanner: scanner)

        let plan = try await coordinator.preview(
            folder: TestFixture.folder(),
            rules: RuleSet(),
            acceptedSuggestions: ["scan.pdf": "Finance/Receipts"]
        )

        #expect(plan.movingEntries.map(\.destinationRelativePath) == ["Finance/Receipts/scan.pdf"])
        // Listed so a receipt already filed there under the same name is seen
        // before the move rather than discovered by it.
        #expect(scanner.inventoriedDirectories == [["Finance/Receipts"]])
    }

    @Test("A name already at the destination is planned around, whatever its case")
    func existingNamesAreNumberedAround() async throws {
        let scanner = ScannerStub(
            candidates: [TestFixture.file("photo.png", type: TestFixture.png)],
            inventory: DestinationInventory(namesByDirectory: ["images": ["Photo.PNG"]])
        )
        let coordinator = makeCoordinator(scanner: scanner)

        let plan = try await coordinator.preview(folder: TestFixture.folder(), rules: RuleSet())

        let entry = try #require(plan.movingEntries.first)
        #expect(entry.conflict == .existingFile)
        #expect(entry.destinationRelativePath == "Images/photo 2.png")
    }

    @Test("Excluded files are named in the plan and never moved")
    func exclusionsReachThePlanner() async throws {
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [
                TestFixture.file("keep.png", type: TestFixture.png),
                TestFixture.file("a.png", type: TestFixture.png)
            ])
        )

        let plan = try await coordinator.preview(
            folder: TestFixture.folder(),
            rules: RuleSet(),
            exclusions: ExclusionPolicy(ignoredNameGlobs: ["keep*"])
        )

        #expect(plan.movingEntries.map(\.candidate.relativePath) == ["a.png"])
        #expect(plan.skipped.map(\.reason) == [.excluded])
    }
}

@Suite("TidyCoordinator — reading the history back")
struct HistoryReadingTests {
    @Test("A journal that lost its history says so, and one that did not says not", arguments: [true, false])
    func historyLossIsPassedOn(lost: Bool) async {
        let journal = JournalSpy()
        journal.lostItsHistory = lost
        let coordinator = makeCoordinator(scanner: ScannerStub(), journal: journal)

        #expect(await coordinator.historyWasLost() == lost)
    }

    @Test("Unfinished tidies are listed newest first")
    func unfinishedTidiesAreNewestFirst() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        for (name, hoursAgo) in [("middle", 2.0), ("newest", 0.0), ("oldest", 5.0)] {
            try await journal.beginIntent(
                TidyIntent(
                    startedAt: TestFixture.now.addingTimeInterval(-hoursAgo * 3_600),
                    sourceFolderID: folder.id,
                    destinationFolderID: folder.id,
                    sourceFolderName: name,
                    plannedMoves: [],
                    appVersion: "1.0"
                )
            )
        }
        let coordinator = makeCoordinator(scanner: ScannerStub(), journal: journal)

        let names = try await coordinator.unfinishedTidies().map(\.sourceFolderName)

        #expect(names == ["newest", "middle", "oldest"])
    }

    @Test("A history that cannot be read is an error, not an empty list")
    func unreadableHistoryThrows() async {
        let journal = JournalSpy()
        journal.failsReading = true
        let coordinator = makeCoordinator(scanner: ScannerStub(), journal: journal)

        await #expect(throws: JournalFailure.self) {
            _ = try await coordinator.history()
        }
    }
}
