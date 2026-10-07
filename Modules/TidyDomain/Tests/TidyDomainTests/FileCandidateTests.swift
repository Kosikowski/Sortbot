import Foundation
import Testing
@testable import TidyDomain

@Suite("FileCandidate — what the rules read off a file")
struct FileCandidateTests {
    @Test("A file is identified by where it sits in the folder")
    func idIsTheRelativePath() {
        #expect(Fixture.file("Inbox/report.pdf").id == "Inbox/report.pdf")
    }

    @Test("Name, base name and extension come from the last component only")
    func nameParts() {
        let file = Fixture.file("v1.2 Drafts/Report.Final.PDF")

        #expect(file.name == "Report.Final.PDF")
        #expect(file.baseName == "Report.Final")
        // Lowercased here, once, so no rule has to remember to.
        #expect(file.pathExtension == "pdf")
    }

    @Test("A name with a dot in it but no extension has no extension for a rule to match")
    func dotWithoutAnExtension() {
        let file = Fixture.file("Drafts/v1.2 Notes")

        #expect(file.pathExtension == "")
        #expect(file.baseName == "v1.2 Notes")
        #expect(!FileCondition.pathExtensionIn(["2 notes"]).evaluate(file, now: Fixture.now))
    }

    @Test("A hidden file's leading dot is not an extension")
    func dotfileParts() {
        let file = Fixture.file(".gitignore", isHidden: true)

        #expect(file.pathExtension == "")
        #expect(file.baseName == ".gitignore")
    }

    @Test(
        "Plain folders are not moved as files; packages and files are",
        arguments: [
            (false, false, true),
            (true, false, false),
            (true, true, true)
        ]
    )
    func movableAsFile(isDirectory: Bool, isPackage: Bool, movable: Bool) {
        let item = Fixture.file("Item", isPackage: isPackage, isDirectory: isDirectory)

        #expect(item.isMovableAsFile == movable)
    }

    @Test("Each date field reads its own date, and added falls back to created")
    func dateFields() {
        let created = Fixture.daysAgo(10)
        let modified = Fixture.daysAgo(5)
        let added = Fixture.daysAgo(1)

        let withAdded = Fixture.file("a.txt", created: created, modified: modified, added: added)
        let withoutAdded = Fixture.file("b.txt", created: created, modified: modified)

        #expect(withAdded.date(for: .created) == created)
        #expect(withAdded.date(for: .modified) == modified)
        #expect(withAdded.date(for: .added) == added)
        #expect(withoutAdded.date(for: .added) == created)
    }

    @Test("With neither added nor created known, there is no date added")
    func noDateAtAll() {
        let file = FileCandidate(relativePath: "a.txt")

        #expect(file.date(for: .added) == nil)
        #expect(file.date(for: .created) == nil)
        #expect(file.date(for: .modified) == nil)
    }

    @Test("A candidate survives a round trip with everything the rules read")
    func codableRoundTrip() throws {
        let candidate = Fixture.file(
            "Inbox/Cafe\u{301}.png",
            type: Fixture.UTI.png,
            byteSize: 4_096,
            created: Fixture.daysAgo(3),
            modified: Fixture.daysAgo(2),
            added: Fixture.daysAgo(1),
            tags: ["Pinned", "Red"],
            cloudStatus: .downloading
        )

        let data = try JSONEncoder().encode(candidate)

        #expect(try JSONDecoder().decode(FileCandidate.self, from: data) == candidate)
    }
}
