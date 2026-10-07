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

    @Test("A star may match nothing at all; a question mark must match something")
    func starAndQuestionMarkAtTheEdges() {
        #expect(GlobPattern.matches(pattern: "*", name: ""))
        #expect(GlobPattern.matches(pattern: "**", name: "a"))
        #expect(GlobPattern.matches(pattern: "a**", name: "a"))
        #expect(!GlobPattern.matches(pattern: "?", name: ""))
        #expect(!GlobPattern.matches(pattern: "*?", name: ""))
        #expect(GlobPattern.matches(pattern: "*?", name: "a"))
        #expect(!GlobPattern.matches(pattern: "report.pdf?", name: "report.pdf"))
    }

    @Test(
        "Backtracking finds a match wherever one exists, and only then",
        arguments: [
            ("*ana", "banana", true),
            ("*a*a*a", "banana", true),
            ("*a*a*a*a", "banana", false),
            ("b*n*", "banana", true),
            ("*.tar.gz", "backup.tar.gz.tar.gz", true),
            ("*.tar.gz", "backup.tar.gz.bak", false)
        ]
    )
    func backtracking(pattern: String, name: String, matches: Bool) {
        #expect(GlobPattern.matches(pattern: pattern, name: name) == matches)
    }

    /// Unlike a shell, which keeps `*` off a leading dot: an exclusion of "*"
    /// means every file, hidden ones included.
    @Test("A star matches a leading dot too")
    func starMatchesDotfiles() {
        #expect(GlobPattern.matches(pattern: "*", name: ".env"))
        #expect(GlobPattern.matches(pattern: "*.env", name: ".env"))
    }

    /// A `*` is legal in a macOS file name. Met as a literal, a star in the
    /// pattern used to be spent on it, leaving nothing to backtrack to.
    @Test(
        "A star in the pattern is a wildcard even where the name has a star",
        arguments: [
            ("*.png", "*foo.png", true),
            ("*.png", "*.png", true),
            ("*", "*", true),
            ("*foo*", "**foo**", true),
            ("a*c", "a*c", true),
            ("a*c", "a*b*c", true),
            ("*.png", "*foo.jpg", false),
            ("a*c", "a*b", false),
            // A question mark still takes exactly one character, star or not.
            ("?.png", "*.png", true),
            ("??.png", "*.png", false)
        ]
    )
    func literalStarInName(pattern: String, name: String, matches: Bool) {
        #expect(GlobPattern.matches(pattern: pattern, name: name) == matches)
    }

    @Test("Brackets are ordinary characters, not a character class")
    func bracketsAreLiteral() {
        #expect(GlobPattern.matches(pattern: "[draft]*", name: "[Draft] notes.txt"))
        #expect(!GlobPattern.matches(pattern: "[abc].txt", name: "a.txt"))
    }

    @Test("A composed pattern matches a decomposed name, as the volume would")
    func unicodeNormalisation() {
        #expect(GlobPattern.matches(pattern: "caf\u{E9}*", name: "Cafe\u{301} menu.pdf"))
        #expect(GlobPattern.matches(pattern: "cafe\u{301}*", name: "CAF\u{C9} MENU.PDF"))
    }

    @Test("A question mark stands for one character as a reader sees it")
    func questionMarkIsOneGrapheme() {
        #expect(GlobPattern.matches(pattern: "caf?.txt", name: "cafe\u{301}.txt"))
        #expect(GlobPattern.matches(pattern: "?.png", name: "\u{1F1F5}\u{1F1F1}.png"))
        #expect(!GlobPattern.matches(pattern: "??.png", name: "\u{1F1F5}\u{1F1F1}.png"))
    }
}
