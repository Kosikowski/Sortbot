import Foundation
import Testing
@testable import TidyDomain

@Suite("RescuedFileDetector")
struct RescuedFileDetectorTests {
    private func record(
        entries: [(source: String, destination: String, undone: Bool)]
    ) -> TidyRecord {
        TidyRecord(
            performedAt: Fixture.now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Downloads",
            entries: entries.map {
                TidyRecordEntry(
                    sourceRelativePath: $0.source,
                    destinationRelativePath: $0.destination,
                    strategy: .move,
                    isUndone: $0.undone
                )
            },
            appVersion: "1.0"
        )
    }

    @Test("A file back where a tidy took it from counts as rescued")
    func detectsRescuedFile() {
        let rescued = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("photo.png")],
            records: [record(entries: [("photo.png", "Images/photo.png", false)])]
        )

        #expect(rescued == ["photo.png"])
    }

    @Test("A file still in its category folder is not rescued")
    func ignoresFilesStillFiled() {
        let rescued = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("Images/photo.png")],
            records: [record(entries: [("photo.png", "Images/photo.png", false)])]
        )

        #expect(rescued.isEmpty)
    }

    @Test("An undone tidy explains the file being back, so it is not a rescue")
    func ignoresUndoneEntries() {
        // Undo put it there; the user did not drag it back.
        let rescued = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("photo.png")],
            records: [record(entries: [("photo.png", "Images/photo.png", true)])]
        )

        #expect(rescued.isEmpty)
    }

    @Test("Only the files that came back are reported")
    func reportsOnlyReturnedFiles() {
        let rescued = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("kept.png"), Fixture.file("elsewhere.png")],
            records: [record(entries: [
                ("kept.png", "Images/kept.png", false),
                ("gone.png", "Images/gone.png", false)
            ])]
        )

        #expect(rescued == ["kept.png"])
    }

    @Test("A file rescued across several tidies is reported once")
    func deduplicatesAcrossRecords() {
        let rescued = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("photo.png")],
            records: [
                record(entries: [("photo.png", "Images/photo.png", false)]),
                record(entries: [("photo.png", "Images/photo 2.png", false)])
            ]
        )

        #expect(rescued == ["photo.png"])
    }

    @Test("Nothing to compare means nothing is claimed")
    func emptyInputs() {
        #expect(RescuedFileDetector.rescuedPaths(candidates: [], records: []).isEmpty)
        #expect(
            RescuedFileDetector.rescuedPaths(
                candidates: [Fixture.file("a.png")],
                records: []
            ).isEmpty
        )
        #expect(
            RescuedFileDetector.rescuedPaths(
                candidates: [],
                records: [record(entries: [("a.png", "Images/a.png", false)])]
            ).isEmpty
        )
    }

    @Test("A partly undone tidy only vouches for the files it put back itself")
    func partlyUndoneRecord() {
        let rescued = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("undone.png"), Fixture.file("Inbox/dragged.png")],
            records: [record(entries: [
                ("undone.png", "Images/undone.png", true),
                ("Inbox/dragged.png", "Images/dragged.png", false)
            ])]
        )

        #expect(rescued == ["Inbox/dragged.png"])
    }
}
