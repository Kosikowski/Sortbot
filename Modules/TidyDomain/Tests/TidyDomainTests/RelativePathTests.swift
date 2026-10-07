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
            // A trailing dot opens no extension, so it stays with the name.
            ("report.", "", "report."),
            (".env.local", "local", ".env"),
            ("archive.TAR.GZ", "GZ", "archive.TAR"),
            ("Cafe\u{301}.pdf", "pdf", "Cafe\u{301}")
        ]
    )
    func extensionAndBaseName(name: String, pathExtension: String, baseName: String) {
        #expect(RelativePath.pathExtension(of: name) == pathExtension)
        #expect(RelativePath.baseName(of: name) == baseName)
    }

    @Test(
        "A dot that does not open an extension leaves the whole name as the base",
        arguments: [
            // A space: a version or an abbreviation, then more name.
            "v1.2 Notes",
            "Mr. Smith",
            "Dr. Who and the Daleks",
            // Digits alone: a time, a decimal, a version.
            "Meeting 12.30",
            "Budget 2026.09",
            "Screenshot 2026-08-30 at 10.15.44",
            "backup.zip.001",
            // A number between hyphens is a version's, not a format's.
            "v1.2-beta",
            "Release 3.0-rc-2",
            // Punctuation, or letters outside ASCII: no format is spelt so.
            "Report.Final!",
            "Notes.to_do",
            "Rapport.\u{C9}t\u{E9}",
            // A hyphen only ever joins two parts.
            "Notes.-draft",
            "Notes.draft-",
            "Notes.to--do",
            // Longer than any extension.
            "notes.ThisIsNotAnExtensionAtAll"
        ]
    )
    func implausibleExtensions(name: String) {
        #expect(RelativePath.pathExtension(of: name) == "")
        #expect(RelativePath.baseName(of: name) == name)
    }

    @Test(
        "Short runs of letters and digits after the last dot are extensions",
        arguments: [
            ("song.mp3", "mp3"),
            ("archive.7z", "7z"),
            ("Font.WOFF2", "WOFF2"),
            ("Photos Library.photoslibrary", "photoslibrary"),
            ("Dev.provisionprofile", "provisionprofile"),
            ("App.xcworkspace", "xcworkspace"),
            ("Report.Final", "Final"),
            // Editors name their own formats with hyphens.
            ("Sortbot.code-workspace", "code-workspace"),
            ("Temp.code-off-snippet", "code-off-snippet"),
            ("Default.sublime-completions", "sublime-completions"),
            ("Notes.to-do", "to-do"),
            // A space earlier in the name is the name's business.
            ("v1.2 Notes.txt", "txt")
        ]
    )
    func plausibleExtensions(name: String, pathExtension: String) {
        #expect(RelativePath.pathExtension(of: name) == pathExtension)
        #expect(RelativePath.baseName(of: name) + "." + pathExtension == name)
    }

    @Test("One character past the longest extension is not an extension")
    func longestExtension() {
        let longest = String(repeating: "a", count: RelativePath.longestExtension)

        #expect(RelativePath.pathExtension(of: "x.\(longest)") == longest)
        #expect(RelativePath.pathExtension(of: "x.\(longest)a") == "")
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
