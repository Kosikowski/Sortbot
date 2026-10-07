import Foundation
import Testing
@testable import TidyDomain

/// A number or a date stamp makes a name longer, and a name the volume cannot
/// hold is a preview promising a move that will fail. What the volume counts
/// is the decomposed form's UTF-8 bytes — see `NameResolver.length(of:)`.
@Suite("Names the volume can hold")
struct NameLengthTests {
    private func a(_ count: Int) -> String {
        String(repeating: "a", count: count)
    }

    private func numbered(_ name: String) -> String {
        NameResolver.availableName(
            for: name,
            in: "Docs",
            inventory: DestinationInventory(namesByDirectory: ["Docs": [name]])
        )
    }

    // MARK: Numbering

    @Test("A name with no room for its number is cut short, keeping the number and the extension")
    func numberingCutsTheBase() {
        // 254 bytes, which "2" and a space would take to 256.
        let name = a(250) + ".pdf"

        let resolved = numbered(name)

        #expect(resolved == a(249) + " 2.pdf")
        #expect(NameResolver.length(of: resolved) == 255)
    }

    @Test("A name that has room for its number is not cut")
    func roomyNamesAreNotCut() {
        #expect(numbered(a(249) + ".pdf") == a(249) + " 2.pdf")
    }

    @Test("Every number down a long run fits, and none repeats")
    func longRunsStayWithinTheLimit() {
        let name = a(251) + ".pdf"
        var inventory = DestinationInventory(namesByDirectory: ["Docs": [name]])
        var given: [String] = []

        // Past ten, so the number grows a digit and the cut has to grow with it.
        for _ in 0 ..< 12 {
            let next = NameResolver.availableName(for: name, in: "Docs", inventory: inventory)
            #expect(NameResolver.length(of: next) <= 255)
            #expect(!inventory.contains(next, in: "Docs"))
            inventory.reserve(next, in: "Docs")
            given.append(next)
        }

        #expect(Set(given).count == given.count)
        #expect(given.first == a(249) + " 2.pdf")
        #expect(given.last == a(248) + " 13.pdf")
    }

    @Test("A compressed tarball keeps its whole extension when cut")
    func compoundExtensionSurvivesTheCut() {
        #expect(numbered(a(248) + ".tar.gz") == a(246) + " 2.tar.gz")
    }

    @Test("The cut leaves no space for the number to follow")
    func cutTrimsTrailingSpace() {
        // The cut lands just after the space, which would leave two before the 2.
        let name = a(248) + " xy.pdf"

        let resolved = numbered(name)

        #expect(resolved == a(248) + " 2.pdf")
    }

    // MARK: Where the cut falls

    @Test("An emoji at the cut is kept or dropped whole, never split")
    func emojiIsNotSplit() {
        // A thumb with a skin tone is two scalars and eight bytes, one character.
        let thumb = "\u{1F44D}\u{1F3FD}"
        let name = a(243) + thumb + ".png"
        #expect(NameResolver.length(of: name) == 255)

        let resolved = numbered(name)

        #expect(resolved == a(243) + " 2.png")
        #expect(!resolved.unicodeScalars.contains("\u{1F44D}"))
    }

    @Test("A family joined by zero-width joiners goes as one")
    func joinedEmojiIsNotSplit() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        let name = a(233) + family + ".png"
        #expect(NameResolver.length(of: name) == 255)

        let resolved = numbered(name)

        #expect(resolved == a(233) + " 2.png")
    }

    @Test("An accent stays on its letter at the cut")
    func combiningMarkStaysWithItsLetter() {
        // Each "é" written as "e" and a combining accent: three bytes, one character.
        let accented = String(repeating: "e\u{301}", count: 83)
        let name = "x" + accented + ".txt"
        #expect(NameResolver.length(of: name) == 254)

        let resolved = numbered(name)

        let base = RelativePath.baseName(of: resolved)
        #expect(base == "x" + String(repeating: "e\u{301}", count: 82) + " 2")
        #expect(NameResolver.length(of: resolved) <= 255)
    }

    /// 127 composed "é" are 254 bytes, and a Mac stores that name. It hands
    /// the volume the decomposed form, though, which is 381 bytes, and the
    /// numbered name is measured that way.
    @Test("A composed accent is measured as the volume is handed it, decomposed")
    func composedAccentsAreMeasuredDecomposed() {
        let name = String(repeating: "\u{E9}", count: 127)

        let resolved = numbered(name)

        #expect(resolved == String(repeating: "\u{E9}", count: 84) + " 2")
        #expect(NameResolver.length(of: resolved) == 254)
    }

    @Test("A run too long to be an extension is cut like the rest of the name")
    func overlongExtensionIsPartOfTheName() {
        let name = "notes." + String(repeating: "x", count: 249)

        let resolved = numbered(name)

        #expect(resolved == "notes." + String(repeating: "x", count: 247) + " 2")
    }

    @Test("The longest extension there is survives the cut whole")
    func longestExtensionIsKept() {
        let ext = String(repeating: "e", count: RelativePath.longestExtension)
        // 255 bytes in all, so the number has to come out of the base.
        let name = a(254 - ext.count) + "." + ext

        let resolved = numbered(name)

        #expect(resolved == a(252 - ext.count) + " 2." + ext)
    }

    @Test("Nothing is cut when even an empty base would not fit")
    func hopelessNamesAreLeftAlone() {
        let tail = " 2." + String(repeating: "x", count: 300)

        #expect(NameResolver.fitting("report", before: tail) == "report" + tail)
    }

    // MARK: Renaming

    @Test("A date prefix cuts the name short rather than overrun the limit")
    func datePrefixFits() {
        // 245 bytes, which the stamp and its space would take to 256.
        let candidate = FileCandidate(
            relativePath: "Inbox/" + a(241) + ".pdf",
            createdAt: Fixture.instant("2026-08-29T10:00:00Z")
        )

        let renamed = RenameStyle.datePrefix(field: .created).newName(for: candidate, calendar: Fixture.utc)

        #expect(renamed == "2026-08-29 " + a(240) + ".pdf")
        #expect(NameResolver.length(of: renamed) == 255)
    }

    @Test("The sortable style cuts what is left of the name, not the stamp or the extension")
    func sortableDateFits() {
        let candidate = FileCandidate(
            relativePath: "Screenshot " + a(220) + " 2026-08-30 at 10.15.44.png",
            createdAt: Fixture.instant("2026-08-29T10:00:00Z")
        )

        let renamed = RenameStyle.sortableDate(field: .created).newName(for: candidate, calendar: Fixture.utc)

        #expect(renamed == "2026-08-29 Screenshot " + a(220) + ".png")
        #expect(NameResolver.length(of: renamed) <= 255)

        let longer = FileCandidate(
            relativePath: "Screenshot " + a(236) + ".png",
            createdAt: Fixture.instant("2026-08-29T10:00:00Z")
        )
        let cut = RenameStyle.sortableDate(field: .created).newName(for: longer, calendar: Fixture.utc)
        #expect(cut == "2026-08-29 Screenshot " + a(229) + ".png")
    }

    @Test("A long name that already opens with a date is left as it is")
    func datedNameIsLeftAlone() {
        let name = "2020-01-01 " + a(240) + ".pdf"
        let candidate = FileCandidate(relativePath: name, createdAt: Fixture.now)

        #expect(RenameStyle.datePrefix(field: .created).newName(for: candidate, calendar: Fixture.utc) == name)
    }
}
