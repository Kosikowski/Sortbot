import Testing
@testable import TidyDomain

@Suite("GlobPattern")
struct GlobPatternTests {
    @Test("Literal patterns match exactly")
    func literal() {
        #expect(GlobPattern.matches(pattern: "report.pdf", name: "report.pdf"))
        #expect(!GlobPattern.matches(pattern: "report.pdf", name: "report.png"))
    }

    @Test("Matching ignores case")
    func caseInsensitive() {
        #expect(GlobPattern.matches(pattern: "Screenshot*", name: "screenshot 2026.png"))
        #expect(GlobPattern.matches(pattern: "*.PNG", name: "photo.png"))
    }

    @Test("Star matches any run, including nothing")
    func star() {
        #expect(GlobPattern.matches(pattern: "*", name: "anything"))
        #expect(GlobPattern.matches(pattern: "a*", name: "a"))
        #expect(GlobPattern.matches(pattern: "*.tmp", name: "build.tmp"))
        #expect(GlobPattern.matches(pattern: "~$*", name: "~$budget.xlsx"))
        #expect(!GlobPattern.matches(pattern: "*.tmp", name: "tmp.build"))
    }

    @Test("Multiple stars backtrack correctly")
    func multipleStars() {
        #expect(GlobPattern.matches(pattern: "*screen*shot*", name: "my screen and shot file"))
        #expect(!GlobPattern.matches(pattern: "*a*b*c*", name: "a b"))
    }

    @Test("Question mark matches exactly one character")
    func questionMark() {
        #expect(GlobPattern.matches(pattern: "IMG_????.jpg", name: "IMG_0421.jpg"))
        #expect(!GlobPattern.matches(pattern: "IMG_????.jpg", name: "IMG_42.jpg"))
    }

    @Test("Empty pattern matches only the empty name")
    func empty() {
        #expect(GlobPattern.matches(pattern: "", name: ""))
        #expect(!GlobPattern.matches(pattern: "", name: "a"))
    }
}
