import Testing
@testable import TidyDomain

@Suite("DestinationInventory")
struct DestinationInventoryTests {
    @Test("Lookup is case-insensitive, matching the default APFS volume")
    func caseInsensitiveLookup() {
        let inventory = DestinationInventory(namesByDirectory: ["Images": ["Report.PDF"]])
        #expect(inventory.contains("report.pdf", in: "Images"))
        #expect(inventory.contains("REPORT.pdf", in: "Images"))
    }

    @Test("Names are scoped to their directory")
    func directoryScoping() {
        let inventory = DestinationInventory(namesByDirectory: ["Images": ["a.png"]])
        #expect(inventory.contains("a.png", in: "Images"))
        #expect(!inventory.contains("a.png", in: "PDFs"))
    }

    @Test("Two spellings of one folder are one folder, as they are on the volume")
    func directoryCaseIsFolded() {
        let inventory = DestinationInventory(
            namesByDirectory: ["Images": ["a.png"], "images": ["b.png"]]
        )
        #expect(inventory.contains("a.png", in: "images"))
        #expect(inventory.contains("b.png", in: "IMAGES"))
    }

    @Test("Reserving a name makes it visible to later lookups")
    func reserve() {
        var inventory = DestinationInventory.empty
        #expect(!inventory.contains("a.png", in: "Images"))
        inventory.reserve("A.PNG", in: "Images")
        #expect(inventory.contains("a.png", in: "Images"))
    }

    @Test("Reserving a name in one spelling of a folder reserves it in every spelling")
    func reserveFoldsTheDirectory() {
        var inventory = DestinationInventory(namesByDirectory: ["Images": ["a.png"]])

        inventory.reserve("b.png", in: "IMAGES")

        #expect(inventory.contains("a.png", in: "images"))
        #expect(inventory.contains("b.png", in: "Images"))
    }

    @Test("What a file looked like is found however its name and folder are spelt")
    func fingerprintLookupIgnoresCase() {
        let seen = FileFingerprint(size: 42, modifiedAt: Fixture.now)
        let inventory = DestinationInventory(
            namesByDirectory: ["Images": ["Photo.PNG"]],
            fingerprints: ["Images": ["Photo.PNG": seen]]
        )

        #expect(inventory.fingerprint(of: "photo.png", in: "IMAGES") == seen)
        #expect(inventory.fingerprint(of: "other.png", in: "Images") == nil)
        #expect(inventory.fingerprint(of: "photo.png", in: "Videos") == nil)
    }

    @Test("A composed and a decomposed spelling are one name, as they are on APFS")
    func unicodeNormalisationIsOneName() {
        let inventory = DestinationInventory(namesByDirectory: ["Docs": ["Cafe\u{301}.pdf"]])

        #expect(inventory.contains("Caf\u{E9}.pdf", in: "Docs"))
    }

    @Test("The root of the destination is a directory like any other")
    func rootDirectory() {
        let inventory = DestinationInventory(namesByDirectory: ["": ["notes.txt"]])

        #expect(inventory.contains("NOTES.txt", in: ""))
        #expect(!inventory.contains("notes.txt", in: "Documents"))
    }
}

@Suite("NameResolver")
struct NameResolverTests {
    @Test("A number already in a name is kept, not continued")
    func trailingNumberIsNotACopyCount() {
        let name = NameResolver.availableName(
            for: "Chapter 12.pdf",
            in: "PDFs",
            inventory: DestinationInventory(namesByDirectory: ["PDFs": ["Chapter 12.pdf"]])
        )
        #expect(name == "Chapter 12 2.pdf")
    }

    @Test("A free name is returned unchanged")
    func freeName() {
        let name = NameResolver.availableName(
            for: "report.pdf",
            in: "PDFs",
            inventory: .empty
        )
        #expect(name == "report.pdf")
    }

    @Test("A taken name gets a Finder-style numeric suffix")
    func firstCollision() {
        let inventory = DestinationInventory(namesByDirectory: ["PDFs": ["report.pdf"]])
        let name = NameResolver.availableName(for: "report.pdf", in: "PDFs", inventory: inventory)
        #expect(name == "report 2.pdf")
    }

    @Test("Numbering continues past existing numbered siblings")
    func repeatedCollisions() {
        let inventory = DestinationInventory(
            namesByDirectory: ["PDFs": ["report.pdf", "report 2.pdf", "report 3.pdf"]]
        )
        let name = NameResolver.availableName(for: "report.pdf", in: "PDFs", inventory: inventory)
        #expect(name == "report 4.pdf")
    }

    @Test("Extensionless names are numbered without a dot")
    func extensionless() {
        let inventory = DestinationInventory(namesByDirectory: ["Docs": ["README"]])
        let name = NameResolver.availableName(for: "README", in: "Docs", inventory: inventory)
        #expect(name == "README 2")
    }

    @Test("Only the final extension is preserved")
    func multipleExtensions() {
        let inventory = DestinationInventory(namesByDirectory: ["Archives": ["backup.tar.gz"]])
        let name = NameResolver.availableName(
            for: "backup.tar.gz",
            in: "Archives",
            inventory: inventory
        )
        #expect(name == "backup.tar 2.gz")
    }

    @Test("Numbering carries on past the four-figure run that used to exhaust it")
    func longNumberedRun() {
        let inventory = DestinationInventory(
            namesByDirectory: ["PDFs": Self.numberedRun(to: 10_000)]
        )

        let name = NameResolver.availableName(for: "report.pdf", in: "PDFs", inventory: inventory)

        #expect(name == "report 10001.pdf")
    }

    @Test("The name handed back is never one the destination already holds")
    func neverHandsBackATakenName() {
        let inventory = DestinationInventory(
            namesByDirectory: ["PDFs": Self.numberedRun(to: 10_000)]
        )

        let name = NameResolver.availableName(for: "report.pdf", in: "PDFs", inventory: inventory)

        // The point of `.keepBoth`: whatever else happens, the name it lands on
        // cannot be one that would overwrite a file.
        #expect(!inventory.contains(name, in: "PDFs"))
    }

    /// "report.pdf" plus "report 2.pdf" … "report N.pdf", with no gaps.
    private static func numberedRun(to last: Int) -> Set<String> {
        var names: Set<String> = ["report.pdf"]
        for suffix in 2 ... last { names.insert("report \(suffix).pdf") }
        return names
    }

    @Test("Collision detection ignores case")
    func caseInsensitiveCollision() {
        let inventory = DestinationInventory(namesByDirectory: ["PDFs": ["Report.pdf"]])
        let name = NameResolver.availableName(for: "report.pdf", in: "PDFs", inventory: inventory)
        #expect(name == "report 2.pdf")
    }

    @Test(
        "The first free number is found however the taken names are spelt",
        arguments: [
            // A gap in the run is filled rather than skipped past.
            ("report.pdf", ["report.pdf", "report 3.pdf"], "report 2.pdf"),
            // Numbered siblings count in any case, as they would on the volume.
            ("report.pdf", ["REPORT.PDF", "Report 2.pdf"], "report 3.pdf"),
            // The file keeps its own spelling of its extension.
            ("Photo.JPG", ["photo.jpg"], "Photo 2.JPG"),
            // A name that already ends in a number gets a number of its own.
            ("report 2.pdf", ["report 2.pdf", "report 2 2.pdf"], "report 2 3.pdf"),
            // A leading dot hides a file; it is not an extension to number before.
            (".env", [".env"], ".env 2"),
            (".env.local", [".env.local"], ".env 2.local"),
            // Composed and decomposed é are one name on disk, and so one clash.
            ("Caf\u{E9}.pdf", ["Cafe\u{301}.pdf"], "Caf\u{E9} 2.pdf")
        ]
    )
    func firstFreeNumber(name: String, taken: [String], expected: String) {
        let inventory = DestinationInventory(namesByDirectory: ["Docs": Set(taken)])

        #expect(NameResolver.availableName(for: name, in: "Docs", inventory: inventory) == expected)
    }

    @Test("A name taken in another folder is free here")
    func takenElsewhereIsFree() {
        let inventory = DestinationInventory(namesByDirectory: ["Images": ["report.pdf"]])

        #expect(NameResolver.availableName(for: "report.pdf", in: "PDFs", inventory: inventory) == "report.pdf")
    }

    @Test("The folder is matched in any case, like the volume")
    func folderCaseIsFolded() {
        let inventory = DestinationInventory(namesByDirectory: ["pdfs": ["report.pdf"]])

        #expect(NameResolver.availableName(for: "report.pdf", in: "PDFs", inventory: inventory) == "report 2.pdf")
    }
}
