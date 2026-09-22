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
}
