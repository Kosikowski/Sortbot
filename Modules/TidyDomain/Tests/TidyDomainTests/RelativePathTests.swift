import Testing
@testable import TidyDomain

@Suite("RelativePath")
struct RelativePathTests {
    @Test("Last component of a nested path")
    func lastComponentNested() {
        #expect(RelativePath.lastComponent(of: "a/b/report.pdf") == "report.pdf")
    }

    @Test("Last component of a bare name is the name itself")
    func lastComponentBare() {
        #expect(RelativePath.lastComponent(of: "report.pdf") == "report.pdf")
    }

    @Test("Parent of a nested path")
    func parentNested() {
        #expect(RelativePath.parent(of: "a/b/report.pdf") == "a/b")
    }

    @Test("Parent of a top-level file is the empty root")
    func parentTopLevel() {
        #expect(RelativePath.parent(of: "report.pdf") == "")
    }

    @Test("Extension is lower-cased by the candidate, raw here")
    func pathExtension() {
        #expect(RelativePath.pathExtension(of: "report.PDF") == "PDF")
        #expect(RelativePath.pathExtension(of: "archive.tar.gz") == "gz")
    }

    @Test("A leading dot marks a hidden file, not an extension")
    func dotfileHasNoExtension() {
        #expect(RelativePath.pathExtension(of: ".gitignore") == "")
        #expect(RelativePath.baseName(of: ".gitignore") == ".gitignore")
    }

    @Test("Base name drops only the final extension")
    func baseName() {
        #expect(RelativePath.baseName(of: "report.pdf") == "report")
        #expect(RelativePath.baseName(of: "archive.tar.gz") == "archive.tar")
        #expect(RelativePath.baseName(of: "README") == "README")
    }

    @Test("Joining skips empty components and strips stray separators")
    func joining() {
        #expect(RelativePath.joining("", "Images") == "Images")
        #expect(RelativePath.joining("Tidied", "Images") == "Tidied/Images")
        #expect(RelativePath.joining("/Tidied/", "/Images/") == "Tidied/Images")
        #expect(RelativePath.joining("", "") == "")
    }

    @Test("Descendant checks match whole components, not string prefixes")
    func isDescendant() {
        #expect(RelativePath.isDescendant("Images/a.png", of: "Images"))
        #expect(RelativePath.isDescendant("Images", of: "Images"))
        #expect(!RelativePath.isDescendant("ImagesOld/a.png", of: "Images"))
        #expect(RelativePath.isDescendant("anything", of: ""))
    }

    @Test("Components split on separators")
    func components() {
        #expect(RelativePath.components(of: "a/b/c.txt") == ["a", "b", "c.txt"])
        #expect(RelativePath.components(of: "").isEmpty)
    }

    @Test("Doubled and trailing separators make no empty components")
    func componentsSkipEmptyRuns() {
        #expect(RelativePath.components(of: "/a//b/") == ["a", "b"])
    }

    @Test(
        "Extension and base name at the edges of what a name can be",
        arguments: [
            ("report.", "", "report"),
            (".env.local", "local", ".env"),
            ("archive.TAR.GZ", "GZ", "archive.TAR"),
            ("Cafe\u{301}.pdf", "pdf", "Cafe\u{301}")
        ]
    )
    func extensionAndBaseName(name: String, pathExtension: String, baseName: String) {
        #expect(RelativePath.pathExtension(of: name) == pathExtension)
        #expect(RelativePath.baseName(of: name) == baseName)
    }

    @Test("A folder is not a descendant of a file inside it")
    func descendantIsOneWay() {
        #expect(!RelativePath.isDescendant("Images", of: "Images/a.png"))
        #expect(RelativePath.isDescendant("Images/Raw/a.png", of: "Images"))
    }
}

@Suite("RelativePath — destination sanitising")
struct RelativePathSanitisingTests {
    @Test(
        "Ordinary folder names survive; traversal does not",
        arguments: [
            ("Finance/Invoices", "Finance/Invoices"),
            ("  Finance  ", "Finance"),
            // Whitespace around a separator belongs to nobody: "Finance /
            // Invoices" names the same two folders as "Finance/Invoices".
            ("Finance / Invoices", "Finance/Invoices"),
            ("Finance/   /Invoices", "Finance/Invoices"),
            // Trimming must not smuggle traversal past the check.
            (" .. ", nil),
            ("Finance/ .. /etc", nil),
            ("/Finance/", "Finance"),
            // A dot inside a name is ordinary; only whole components are refused.
            ("v1.2 Archive", "v1.2 Archive"),
            ("..", nil),
            ("../Elsewhere", nil),
            ("Finance/../../etc", nil),
            ("./Finance", nil),
            ("Finance/./Invoices", nil),
            ("", nil),
            ("   ", nil),
            ("/", nil),
            // Doubled separators name no folder of their own.
            ("Finance//Invoices", "Finance/Invoices"),
            // Tabs and newlines are whitespace as much as spaces are.
            ("Finance\t/\nInvoices\n", "Finance/Invoices"),
            // Three dots are a name, not a step up.
            ("...", "...")
        ]
    )
    func sanitising(input: String, expected: String?) {
        #expect(RelativePath.sanitisedDirectory(input) == expected)
    }
}

@Suite("RelativePath — component sanitising")
struct RelativePathComponentTests {
    @Test("Traversal is dropped rather than refused, and whitespace with it")
    func dropsTraversalAndWhitespace() {
        #expect(RelativePath.sanitisedComponents("Finance / Invoices") == ["Finance", "Invoices"])
        #expect(RelativePath.sanitisedComponents("../../etc") == ["etc"])
        #expect(RelativePath.sanitisedComponents("./Finance") == ["Finance"])
        #expect(RelativePath.sanitisedComponents("..").isEmpty)
        #expect(RelativePath.sanitisedComponents("").isEmpty)
        #expect(RelativePath.sanitisedComponents("Finance/./Invoices//") == ["Finance", "Invoices"])
    }

    @Test("A dot inside a name is ordinary, as it is on disk")
    func keepsDotsInsideNames() {
        #expect(RelativePath.sanitisedComponents("v1.2 Archive") == ["v1.2 Archive"])
        #expect(RelativePath.sanitisedComponents(".gitignore") == [".gitignore"])
    }
}
