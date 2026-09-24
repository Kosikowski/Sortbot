import Foundation
import Testing
@testable import TidyDomain

@Suite("ExclusionPolicy")
struct ExclusionPolicyTests {
    @Test("Hidden files are excluded by default and includable on request")
    func hiddenFiles() {
        let file = Fixture.file(".env", isHidden: true)
        #expect(ExclusionPolicy.standard.excludes(file))
        #expect(!ExclusionPolicy(skipsHiddenFiles: false).excludes(file))
    }

    @Test("Symbolic links and aliases are excluded by default")
    func symbolicLinks() {
        let link = Fixture.file("shortcut", isSymbolicLink: true)
        #expect(ExclusionPolicy.standard.excludes(link))
        #expect(!ExclusionPolicy(skipsSymbolicLinks: false).excludes(link))
    }

    @Test("An ignored path excludes the file itself")
    func ignoredExactPath() {
        let policy = ExclusionPolicy(ignoredRelativePaths: ["keep.pdf"])
        #expect(policy.excludes(Fixture.file("keep.pdf")))
        #expect(!policy.excludes(Fixture.file("other.pdf")))
    }

    @Test("An ignored folder excludes its whole subtree, matching whole components")
    func ignoredSubtree() {
        let policy = ExclusionPolicy(ignoredRelativePaths: ["Projects"])
        #expect(policy.excludes(Fixture.file("Projects/a.txt")))
        #expect(policy.excludes(Fixture.file("Projects/nested/b.txt")))
        #expect(!policy.excludes(Fixture.file("ProjectsArchive/c.txt")))
    }

    @Test("Name globs exclude by file name")
    func nameGlobs() {
        let policy = ExclusionPolicy(ignoredNameGlobs: ["*.tmp", "~$*"])
        #expect(policy.excludes(Fixture.file("build.tmp")))
        #expect(policy.excludes(Fixture.file("~$budget.xlsx")))
        #expect(!policy.excludes(Fixture.file("budget.xlsx")))
    }

    @Test("The pinned tag excludes regardless of case")
    func pinnedTag() {
        let policy = ExclusionPolicy(pinnedTag: "Pinned")
        #expect(policy.excludes(Fixture.file("a.txt", tags: ["pinned"])))
        #expect(!policy.excludes(Fixture.file("b.txt", tags: ["Work"])))
    }

    @Test("With no rules configured nothing ordinary is excluded")
    func permissivePolicy() {
        let policy = ExclusionPolicy(skipsHiddenFiles: false, skipsSymbolicLinks: false)
        #expect(!policy.excludes(Fixture.file("a.txt")))
    }

    @Test("An ignored subfolder takes only its own subtree")
    func nestedIgnoredFolder() {
        let policy = ExclusionPolicy(ignoredRelativePaths: ["Projects/Keep"])

        #expect(policy.excludes(Fixture.file("Projects/Keep")))
        #expect(policy.excludes(Fixture.file("Projects/Keep/deep/a.txt")))
        #expect(!policy.excludes(Fixture.file("Projects/other.txt")))
        #expect(!policy.excludes(Fixture.file("Projects")))
    }

    @Test("An ignored path typed composed still matches a name stored decomposed")
    func ignoredPathIgnoresNormalisation() {
        let policy = ExclusionPolicy(ignoredRelativePaths: ["Caf\u{E9}"])

        #expect(policy.excludes(Fixture.file("Cafe\u{301}/menu.pdf")))
    }

    @Test("Name patterns judge the file's own name, not the folders above it")
    func globsMatchTheNameOnly() {
        let policy = ExclusionPolicy(ignoredNameGlobs: ["Projects*"])

        #expect(!policy.excludes(Fixture.file("Projects/a.txt")))
        #expect(policy.excludes(Fixture.file("Inbox/Projects 2026.txt")))
    }

    @Test("The pinned tag is found among a file's other tags")
    func pinnedTagAmongOthers() {
        let policy = ExclusionPolicy(pinnedTag: "Pinned")

        #expect(policy.excludes(Fixture.file("a.txt", tags: ["Work", "PINNED", "Red"])))
        #expect(!policy.excludes(Fixture.file("b.txt")))
    }

    @Test("The ignore list survives a round trip through storage")
    func codableRoundTrip() throws {
        let policy = ExclusionPolicy(
            ignoredRelativePaths: ["Projects", "tax-return.pdf"],
            ignoredNameGlobs: ["*.tmp", "~$*"],
            pinnedTag: "Pinned",
            skipsHiddenFiles: false,
            skipsSymbolicLinks: true
        )

        let data = try JSONEncoder().encode(policy)

        #expect(try JSONDecoder().decode(ExclusionPolicy.self, from: data) == policy)
    }
}
