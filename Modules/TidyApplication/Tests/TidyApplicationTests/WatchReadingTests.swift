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

    /// Forget in Settings has to stick. The journal still holds the tidy that
    /// filed the file, and the file is still back where it was, so without
    /// the forgotten moment every read found it moved back again.
    @Test("A file the user told the app to forget is not found moved back again from the same tidy")
    func forgottenStaysForgotten() async throws {
        let scanner = ScannerStub(candidates: [image("photo.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [record(from: downloads, [("photo.png", "Images/photo.png")])])
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600, learnedExceptions: ["photo.png"])
        policy.forgetException("photo.png", at: TestFixture.now.addingTimeInterval(60))

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: policy)

        #expect(reading.movedBack.isEmpty)
        #expect(reading.plan.movingEntries.map(\.candidate.name) == ["photo.png"])
    }

    @Test("A tidy after the Forget that moves the file again is new evidence, and counts")
    func laterTidyCountsAgain() async throws {
        let scanner = ScannerStub(candidates: [image("photo.png", addedHoursAgo: 5)])
        let earlier = record(from: downloads, [("photo.png", "Images/photo.png")])
        let later = TidyRecord(
            performedAt: TestFixture.now.addingTimeInterval(120),
            sourceFolderID: downloads.id,
            destinationFolderID: downloads.id,
            sourceFolderName: downloads.displayName,
            entries: [TidyRecordEntry(sourceRelativePath: "photo.png", destinationRelativePath: "Images/photo.png", strategy: .move)],
            appVersion: "1.0"
        )
        let journal = JournalSpy(records: [earlier, later])
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600, learnedExceptions: ["photo.png"])
        policy.forgetException("photo.png", at: TestFixture.now.addingTimeInterval(60))

        let reading = try await coordinator(scanner: scanner, journal: journal)
            .watchReading(folder: downloads, rules: RuleSet(), watch: policy)

        #expect(reading.movedBack == ["photo.png"])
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

    // MARK: A destination inside the folder being tidied

    @Test("Files already filed into a destination inside the folder are not planned again")
    func nestedDestinationLeftOut() async throws {
        let desktop = TestFixture.folder("/Users/tester/Desktop")
        let sorted = TestFixture.folder("/Users/tester/Desktop/Sorted")
        let scanner = ScannerStub(candidates: [
            image("Sorted/Images/a.png", addedHoursAgo: 5),
            FileCandidate(relativePath: "Sorted", isDirectory: true),
            image("b.png", addedHoursAgo: 5)
        ])

        let plan = try await coordinator(scanner: scanner).preview(
            folder: desktop,
            destination: sorted,
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true, movesFolders: true)
        )

        #expect(plan.movingEntries.map(\.candidate.relativePath) == ["b.png"])
        #expect(plan.allCandidates.allSatisfy { !$0.relativePath.hasPrefix("Sorted") })
        #expect(scanner.requests.first?.skippedSubtrees == ["Sorted"])
    }

    @Test("A folder holding a destination deeper inside the folder is not planned into it")
    func folderHoldingTheDestinationStays() async throws {
        let desktop = TestFixture.folder("/Users/tester/Desktop")
        let sorted = TestFixture.folder("/Users/tester/Desktop/Projects/Sorted")
        let scanner = ScannerStub(candidates: [
            FileCandidate(relativePath: "Projects", isDirectory: true),
            FileCandidate(relativePath: "Other", isDirectory: true)
        ])

        let plan = try await coordinator(scanner: scanner).preview(
            folder: desktop,
            destination: sorted,
            rules: RuleSet(custom: [KindRules.desktopArchive()], builtIn: []),
            options: TidyOptions(includesSubfolders: true, movesFolders: true)
        )

        #expect(plan.movingEntries.map(\.candidate.relativePath) == ["Other"])
        #expect(plan.skipped.map(\.candidate.relativePath) == ["Projects"])
    }

    @Test("A destination that is not inside the folder leaves the scan whole")
    func separateDestinationScansEverything() async throws {
        let scanner = ScannerStub(candidates: [image("a.png", addedHoursAgo: 5)])

        _ = try await coordinator(scanner: scanner).preview(folder: downloads, destination: archive, rules: RuleSet())

        #expect(scanner.requests.first?.skippedSubtrees.isEmpty == true)
    }

    @Test("Where one folder sits inside another is read past case and a trailing slash")
    func relativePathOfNestedFolder() {
        let outer = URL(fileURLWithPath: "/Users/tester/Desktop/", isDirectory: true)
        #expect(TidyCoordinator.relativePath(of: URL(fileURLWithPath: "/Users/tester/desktop/Sorted/2026"), inside: outer) == "Sorted/2026")
        #expect(TidyCoordinator.relativePath(of: URL(fileURLWithPath: "/Users/tester/Desktop"), inside: outer) == nil)
        #expect(TidyCoordinator.relativePath(of: URL(fileURLWithPath: "/Users/tester/Desktop2/x"), inside: outer) == nil)
        #expect(TidyCoordinator.relativePath(of: URL(fileURLWithPath: "/Users/tester"), inside: outer) == nil)
    }

    @Test("On a volume that tells case apart, a folder spelt otherwise is another folder")
    func relativePathOnACaseSensitiveVolume() {
        let outer = URL(fileURLWithPath: "/Volumes/Work/Docs", isDirectory: true)
        let sameCase = URL(fileURLWithPath: "/Volumes/Work/Docs/Sorted")
        let otherCase = URL(fileURLWithPath: "/Volumes/Work/docs/Sorted")

        #expect(TidyCoordinator.relativePath(of: sameCase, inside: outer, caseSensitive: true) == "Sorted")
        #expect(TidyCoordinator.relativePath(of: otherCase, inside: outer, caseSensitive: true) == nil)
        #expect(TidyCoordinator.relativePath(of: otherCase, inside: outer, caseSensitive: false) == "Sorted")
    }

    @Test("Asked of a real folder, the volume's own answer is used")
    func relativePathAsksTheVolume() throws {
        let outer = FileManager.default.temporaryDirectory
            .appending(path: "RelativePath-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outer, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outer) }
        let values = try outer.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        let tellsCaseApart = try #require(values.volumeSupportsCaseSensitiveNames as Bool?)
        let otherCase = URL(fileURLWithPath: outer.path.uppercased() + "/Sorted")

        #expect((TidyCoordinator.relativePath(of: otherCase, inside: outer) == nil) == tellsCaseApart)
        #expect(TidyCoordinator.relativePath(of: outer.appending(path: "Sorted"), inside: outer) == "Sorted")
    }
}

