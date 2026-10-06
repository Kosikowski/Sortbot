import Foundation
import Testing
@testable import TidyDomain

@Suite("RescuedFileDetector")
struct RescuedFileDetectorTests {
    private let downloads = FolderID()
    private let archive = FolderID()

    private func record(
        filedInto destination: FolderID? = nil,
        entries: [(source: String, destination: String, undone: Bool)]
    ) -> TidyRecord {
        TidyRecord(
            performedAt: Fixture.now,
            sourceFolderID: downloads,
            destinationFolderID: destination ?? downloads,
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

    /// Every recorded move answered the same way.
    private func rescued(
        _ candidates: [String],
        _ records: [TidyRecord],
        filing: RescuedFileDetector.Filing = .gone
    ) -> Set<String> {
        RescuedFileDetector.rescuedPaths(
            candidates: candidates.map { Fixture.file($0) },
            records: records,
            filing: { _, _ in filing }
        )
    }

    // MARK: What counts as moved back

    @Test("A file back where a tidy took it from, with the filed one gone, was moved back")
    func detectsRescuedFile() {
        #expect(rescued(["photo.png"], [record(entries: [("photo.png", "Images/photo.png", false)])]) == ["photo.png"])
    }

    /// The false positive this guards against: a second download of a common
    /// name arrives while the first is still in its category folder.
    @Test("A newcomer of the same name is not a rescue while the filed one is still filed")
    func sameNameWhileStillFiledIsANewcomer() {
        let found = rescued(
            ["invoice.pdf"],
            [record(entries: [("invoice.pdf", "Documents/invoice.pdf", false)])],
            filing: .stillFiled
        )

        #expect(found.isEmpty)
    }

    @Test("A file still in its category folder is not rescued")
    func ignoresFilesStillFiled() {
        #expect(rescued(["Images/photo.png"], [record(entries: [("photo.png", "Images/photo.png", false)])]).isEmpty)
    }

    @Test("An undone tidy explains the file being back, so it is not a rescue")
    func ignoresUndoneEntries() {
        // Undo put it there; the user did not drag it back.
        #expect(rescued(["photo.png"], [record(entries: [("photo.png", "Images/photo.png", true)])]).isEmpty)
    }

    @Test("Only the files that came back are reported")
    func reportsOnlyReturnedFiles() {
        let found = rescued(
            ["kept.png", "elsewhere.png"],
            [record(entries: [
                ("kept.png", "Images/kept.png", false),
                ("gone.png", "Images/gone.png", false)
            ])]
        )

        #expect(found == ["kept.png"])
    }

    @Test("A file rescued across several tidies is reported once")
    func deduplicatesAcrossRecords() {
        let found = rescued(
            ["photo.png"],
            [
                record(entries: [("photo.png", "Images/photo.png", false)]),
                record(entries: [("photo.png", "Images/photo 2.png", false)])
            ]
        )

        #expect(found == ["photo.png"])
    }

    @Test("Nothing to compare means nothing is claimed")
    func emptyInputs() {
        #expect(rescued([], []).isEmpty)
        #expect(rescued(["a.png"], []).isEmpty)
        #expect(rescued([], [record(entries: [("a.png", "Images/a.png", false)])]).isEmpty)
    }

    @Test("A partly undone tidy only vouches for the files it put back itself")
    func partlyUndoneRecord() {
        let found = rescued(
            ["undone.png", "Inbox/dragged.png"],
            [record(entries: [
                ("undone.png", "Images/undone.png", true),
                ("Inbox/dragged.png", "Images/dragged.png", false)
            ])]
        )

        #expect(found == ["Inbox/dragged.png"])
    }

    // MARK: Files the tidy renamed

    /// Keep Both numbered it, or a rule renamed it: dragged back, it keeps the
    /// name the tidy gave it, and that is the name it is found under.
    @Test("A file the tidy renamed is found back under its new name")
    func renamedFileDraggedBack() {
        let found = rescued(
            ["Screenshot 2026-10-05 at 09.14.png"],
            [record(entries: [("Screen Shot.png", "Screenshots/Screenshot 2026-10-05 at 09.14.png", false)])]
        )

        #expect(found == ["Screenshot 2026-10-05 at 09.14.png"])
    }

    @Test("A renamed file is found back in the subfolder it was taken from")
    func renamedFileBackInItsSubfolder() {
        let found = rescued(
            ["Inbox/report 2.pdf"],
            [record(entries: [("Inbox/report.pdf", "PDFs/report 2.pdf", false)])]
        )

        #expect(found == ["Inbox/report 2.pdf"])
    }

    @Test("Under the new name, nothing is claimed while the filed one cannot be looked at")
    func renamedReturnNeedsALook() {
        let found = rescued(
            ["report 2.pdf"],
            [record(filedInto: archive, entries: [("report.pdf", "PDFs/report 2.pdf", false)])],
            filing: .unknown
        )

        #expect(found.isEmpty)
    }

    @Test("Under the old name, a file is taken as moved back when the filed one cannot be looked at")
    func plainReturnWithoutALook() {
        let found = rescued(
            ["report.pdf"],
            [record(filedInto: archive, entries: [("report.pdf", "PDFs/report.pdf", false)])],
            filing: .unknown
        )

        #expect(found == ["report.pdf"])
    }

    /// A rule that renames a file where it stands files it at an address in
    /// the folder itself; finding it there is finding it filed.
    @Test("A file renamed where it stood is not mistaken for one moved back")
    func renameInPlaceIsTheFiledFile() {
        let found = rescued(
            ["2026-10-05 scan.pdf"],
            [record(entries: [("scan.pdf", "2026-10-05 scan.pdf", false)])]
        )

        #expect(found.isEmpty)
    }

    @Test("Renamed back by hand where it stood, a file renamed in place was taken back")
    func renameInPlaceUndoneByHand() {
        let found = rescued(["scan.pdf"], [record(entries: [("scan.pdf", "2026-10-05 scan.pdf", false)])])

        #expect(found == ["scan.pdf"])
    }

    // MARK: What is asked

    @Test("Only moves a present file could be the return of are looked up")
    func asksOnlyAboutCandidatesPresent() {
        var asked: [String] = []
        _ = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("back.png")],
            records: [record(entries: [
                ("back.png", "Images/back.png", false),
                ("away.png", "Images/away.png", false),
                ("undone.png", "Images/undone.png", true)
            ])],
            filing: { _, entry in
                asked.append(entry.sourceRelativePath)
                return .gone
            }
        )

        #expect(asked == ["back.png"])
    }

    @Test("Each recorded move is judged by its own filing")
    func answersArePerEntry() {
        let found = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("a.png"), Fixture.file("b.png")],
            records: [record(entries: [
                ("a.png", "Images/a.png", false),
                ("b.png", "Images/b.png", false)
            ])],
            filing: { _, entry in entry.sourceRelativePath == "a.png" ? .gone : .stillFiled }
        )

        #expect(found == ["a.png"])
    }
}
