import Foundation
import Testing
@testable import TidyApplication
import TidyDomain

/// The coordinator's side of watching: a preview of a watched folder leaves
/// alone what the watch is holding back, and a watch reading tells a file the
/// user moved back from a newcomer that merely shares its name.
@Suite("TidyCoordinator — reading a watched folder")
struct WatchReadingTests {
    private let downloads = TestFixture.folder("/Users/tester/Downloads")
    private let archive = TestFixture.folder("/Users/tester/Archive")

    private func coordinator(
        scanner: any FolderScanning,
        journal: JournalSpy = JournalSpy(),
        mover: MoverSpy = MoverSpy()
    ) -> TidyCoordinator {
        TidyCoordinator(
            scanner: scanner,
            mover: mover,
            journal: journal,
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
    }

    private func image(_ name: String, addedHoursAgo hours: Double) -> FileCandidate {
        let added = TestFixture.now.addingTimeInterval(-hours * 3_600)
        return FileCandidate(relativePath: name, type: TestFixture.png, createdAt: added, addedAt: added)
    }

    private func record(
        from source: FolderReference,
        into destination: FolderReference? = nil,
        _ moves: [(String, String)]
    ) -> TidyRecord {
        TidyRecord(
            performedAt: TestFixture.now,
            sourceFolderID: source.id,
            destinationFolderID: (destination ?? source).id,
            sourceFolderName: source.displayName,
            entries: moves.map { TidyRecordEntry(sourceRelativePath: $0.0, destinationRelativePath: $0.1, strategy: .move) },
            appVersion: "1.0"
        )
    }

    private let watch = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600, learnedExceptions: ["kept.png"])

    // MARK: Previews

    @Test("A preview of a watched folder moves neither settling files nor ones moved back")
    func previewHoldsBack() async throws {
        let scanner = ScannerStub(candidates: [
            image("old.png", addedHoursAgo: 5),
            image("new.png", addedHoursAgo: 0.2),
            image("kept.png", addedHoursAgo: 50)
        ])

        let plan = try await coordinator(scanner: scanner).preview(folder: downloads, rules: RuleSet(), watch: watch)

        #expect(plan.movingEntries.map(\.candidate.name) == ["old.png"])
        #expect(Set(plan.skipped.map(\.reason)) == [.settling, .movedBack])
    }

    @Test("What was held back in the preview is not moved by the tidy")
    func tidyMovesOnlyWhatThePreviewMoved() async throws {
        let scanner = ScannerStub(candidates: [image("old.png", addedHoursAgo: 5), image("new.png", addedHoursAgo: 0.2)])
        let mover = MoverSpy()
        let coordinator = coordinator(scanner: scanner, mover: mover)

        let plan = try await coordinator.preview(folder: downloads, rules: RuleSet(), watch: watch)
        _ = try await coordinator.execute(plan: plan, folder: downloads)

        #expect(mover.requests.flatMap(\.operations).map(\.sourceRelativePath) == ["old.png"])
    }

    @Test("A preview of a folder that is not watched holds nothing back")
    func unwatchedPreviewMovesEverything() async throws {
        let scanner = ScannerStub(candidates: [image("old.png", addedHoursAgo: 5), image("new.png", addedHoursAgo: 0.2)])

        let plan = try await coordinator(scanner: scanner).preview(folder: downloads, rules: RuleSet())

        #expect(plan.movingCount == 2)
    }

    @Test("A watch reading is taken as of the moment it is given")
    func readingUsesTheGivenMoment() async throws {
        let scanner = ScannerStub(candidates: [image("new.png", addedHoursAgo: 0.5)])
        let coordinator = coordinator(scanner: scanner)

        let now = try await coordinator.watchReading(folder: downloads, rules: RuleSet(), watch: watch)
        let later = try await coordinator.watchReading(
            folder: downloads, rules: RuleSet(), watch: watch,
            at: TestFixture.now.addingTimeInterval(3_600)
        )

        #expect(now.plan.settlingEntries.count == 1)
        #expect(later.plan.movingCount == 1)
    }

    // MARK: Moved back

    @Test("A file back at its old address, with the filed one gone, was moved back")
    func movedBackWhenTheFiledOneIsGone() async throws {
        let scanner = ScannerStub(candidates: [image("photo.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [record(from: downloads, [("photo.png", "Images/photo.png")])])

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: watch)

        #expect(reading.movedBack == ["photo.png"])
        // Only where that move filed into was looked at.
        #expect(scanner.inventoryRequests.contains { $0.root == downloads.url && $0.directories == ["Images"] })
    }

    @Test("A newcomer is not taken for a file moved back while the filed one is still filed")
    func newcomerWhileStillFiled() async throws {
        let scanner = ScannerStub(
            candidates: [image("photo.png", addedHoursAgo: 5)],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )
        let journal = JournalSpy(records: [record(from: downloads, [("photo.png", "Images/photo.png")])])

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: watch)

        #expect(reading.movedBack.isEmpty)
    }

    @Test("A file the tidy renamed is recognised when dragged back under its new name")
    func renamedReturn() async throws {
        let scanner = ScannerStub(candidates: [image("photo 2.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [record(from: downloads, [("photo.png", "Images/photo 2.png")])])

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: watch)

        #expect(reading.movedBack == ["photo 2.png"])
    }

    @Test("A move into today's destination is checked in that destination")
    func checksTheDestinationFolder() async throws {
        let scanner = ScannerStub(candidates: [image("photo.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [record(from: downloads, into: archive, [("photo.png", "Images/photo.png")])])

        let reading = try await coordinator(scanner: scanner, journal: journal).watchReading(
            folder: downloads, destination: archive, rules: RuleSet(), watch: watch
        )

        #expect(reading.movedBack == ["photo.png"])
        #expect(scanner.inventoryRequests.contains { $0.root == archive.url && $0.directories == ["Images"] })
    }

    /// The folder it was filed into is not open to this reading, so only the
    /// plainest case is taken.
    @Test("A move into a folder no longer filed into is judged without a look")
    func movesIntoAnotherFolderAreJudgedCautiously() async throws {
        let scanner = ScannerStub(candidates: [image("photo.png", addedHoursAgo: 5), image("scan 2.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [record(from: downloads, into: archive, [
            ("photo.png", "Images/photo.png"),
            ("scan.png", "Images/scan 2.png")
        ])])

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: watch)

        #expect(reading.movedBack == ["photo.png"])
        #expect(!scanner.inventoryRequests.contains { $0.root == archive.url })
    }

    @Test("A directory that could not be listed says nothing about what is in it")
    func unlistedDirectoryIsUnknown() async throws {
        let scanner = ScriptableScanner(candidates: [image("photo 2.png", addedHoursAgo: 5)])
        scanner.inventoryUnreadable = ["Images"]
        let journal = JournalSpy(records: [record(from: downloads, [("photo.png", "Images/photo 2.png")])])

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: watch)

        // Renamed, and nobody could look: not claimed.
        #expect(reading.movedBack.isEmpty)
    }

    @Test("A history that cannot be read finds nothing moved back, and still reads the folder")
    func unreadableJournal() async throws {
        let scanner = ScannerStub(candidates: [image("photo.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [record(from: downloads, [("photo.png", "Images/photo.png")])])
        journal.failsReading = true

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: watch)

        #expect(reading.movedBack.isEmpty)
        #expect(reading.plan.movingCount == 1)
    }

    @Test("Another folder's history is no evidence about this one")
    func otherFoldersHistoryIsIgnored() async throws {
        let scanner = ScannerStub(candidates: [image("photo.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [record(from: archive, [("photo.png", "Images/photo.png")])])

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: watch)

        #expect(reading.movedBack.isEmpty)
    }

    @Test("A plain preview never looks for files moved back")
    func previewDoesNotSearchHistory() async throws {
        let scanner = ScannerStub(candidates: [image("photo.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [record(from: downloads, [("photo.png", "Images/photo.png")])])

        _ = try await coordinator(scanner: scanner, journal: journal).preview(folder: downloads, rules: RuleSet(), watch: watch)

        #expect(journal.readCount == 0)
    }
}
