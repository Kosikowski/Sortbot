import Foundation
import Testing
@testable import TidyDomain

@Suite("RenameStyle")
struct RenameStyleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func file(_ name: String, created: Date? = nil) -> FileCandidate {
        FileCandidate(
            relativePath: name,
            createdAt: created ?? Date(timeIntervalSince1970: 1_788_000_000),
            modifiedAt: created ?? Date(timeIntervalSince1970: 1_788_000_000)
        )
    }

    @Test("Keeping the original name changes nothing")
    func keepOriginal() {
        #expect(RenameStyle.keepOriginal.newName(for: file("Report.pdf"), calendar: calendar) == "Report.pdf")
        #expect(!RenameStyle.keepOriginal.isRenaming)
    }

    @Test("A date prefix sorts chronologically and keeps the original name")
    func datePrefix() {
        let name = RenameStyle.datePrefix(field: .created)
            .newName(for: file("Report.pdf"), calendar: calendar)

        #expect(name == "2026-08-29 Report.pdf")
    }

    @Test("A file already carrying its prefix is not prefixed twice")
    func doesNotDoublePrefix() {
        let name = RenameStyle.datePrefix(field: .created)
            .newName(for: file("2026-08-29 Report.pdf"), calendar: calendar)

        #expect(name == "2026-08-29 Report.pdf")
    }

    @Test(
        "A name that already opens with a date is left to keep it",
        arguments: [
            // The file's own date, and somebody else's: neither earns a second
            // stamp, and neither is overwritten by this style.
            ("2026-08-29 Report.pdf", "2026-08-29 Report.pdf"),
            ("2020-01-01 Report.pdf", "2020-01-01 Report.pdf"),
            // Only the shape this style writes counts as a date prefix.
            ("20260829 Report.pdf", "2026-08-29 20260829 Report.pdf"),
            ("2026-08-2900 Report.pdf", "2026-08-29 2026-08-2900 Report.pdf"),
            ("Report 2020-01-01.pdf", "2026-08-29 Report 2020-01-01.pdf")
        ]
    )
    func doesNotStackDatePrefixes(name: String, expected: String) {
        #expect(
            RenameStyle.datePrefix(field: .created).newName(for: file(name), calendar: calendar)
                == expected
        )
    }

    @Test("The sortable style does replace a date already in the name")
    func sortableDateReplacesAnExistingDate() {
        // The division of labour between the two styles: `.datePrefix` adds and
        // never removes, `.sortableDate` promises the file's own date at the
        // front and strips first to keep that promise.
        let name = RenameStyle.sortableDate(field: .created)
            .newName(for: file("2020-01-01 Report.pdf"), calendar: calendar)

        #expect(name == "2026-08-29 Report.pdf")
    }

    @Test("A screenshot's own date is moved to the front rather than repeated")
    func sortableDateRewritesScreenshots() {
        let name = RenameStyle.sortableDate(field: .created)
            .newName(for: file("Screenshot 2026-08-30 at 10.15.44.png"), calendar: calendar)

        #expect(name == "2026-08-29 Screenshot.png")
    }

    @Test(
        "Dates and times are stripped in the orders they really appear",
        arguments: [
            "Screenshot 2026-08-30 at 10.15.44.png",
            "Screenshot 30-08-2026.png",
            "Screenshot 2026_08_30 10:15.png",
            // A 12-hour Mac writes the time with AM or PM after it — lately
            // behind a narrow no-break space rather than an ordinary one.
            "Screenshot 2026-08-30 at 9.05.07 AM.png",
            "Screenshot 2026-08-30 at 10.15.44\u{202F}PM.png"
        ]
    )
    func stripsVariousDateFormats(name: String) {
        let renamed = RenameStyle.sortableDate(field: .created)
            .newName(for: file(name), calendar: calendar)

        #expect(renamed == "2026-08-29 Screenshot.png")
    }

    @Test("A file with no date keeps its name rather than gaining a half-formed one")
    func missingDateKeepsName() {
        let undated = FileCandidate(relativePath: "Report.pdf", createdAt: nil)

        #expect(RenameStyle.datePrefix(field: .created).newName(for: undated, calendar: calendar) == "Report.pdf")
        #expect(RenameStyle.sortableDate(field: .created).newName(for: undated, calendar: calendar) == "Report.pdf")
    }

    @Test("An extensionless file is still renamed sensibly")
    func extensionlessFile() {
        let name = RenameStyle.datePrefix(field: .created)
            .newName(for: file("README"), calendar: calendar)

        #expect(name == "2026-08-29 README")
    }

    @Test("The sortable style moves the date of an extensionless name to the front too")
    func sortableDateWithoutAnExtension() {
        let name = RenameStyle.sortableDate(field: .created)
            .newName(for: file("Notes 2026-08-30"), calendar: calendar)

        #expect(name == "2026-08-29 Notes")
    }

    /// The seconds after the last dot used to be taken for an extension, and
    /// came back as one: "2026-08-29 Screenshot.44".
    @Test("A time in an extensionless name is not mistaken for an extension")
    func sortableDateWithATimeAndNoExtension() {
        let name = RenameStyle.sortableDate(field: .created)
            .newName(for: file("Screenshot 2026-08-30 at 10.15.44"), calendar: calendar)

        #expect(name == "2026-08-29 Screenshot")
    }

    @Test("A compressed tarball loses its date and keeps its whole extension")
    func sortableDateKeepsACompoundExtension() {
        let name = RenameStyle.sortableDate(field: .created)
            .newName(for: file("backup 2026-08-30.tar.gz"), calendar: calendar)

        #expect(name == "2026-08-29 backup.tar.gz")
    }

    @Test("Only keeping the original name is not a rename")
    func whichStylesRename() {
        #expect(RenameStyle.datePrefix(field: .modified).isRenaming)
        #expect(RenameStyle.sortableDate(field: .added).isRenaming)
    }

    @Test("A name that is nothing but a date keeps something to identify it")
    func nameThatIsOnlyADate() {
        let name = RenameStyle.sortableDate(field: .created)
            .newName(for: file("2026-08-30.png"), calendar: calendar)

        // Stripping would leave nothing, so the original stem is kept.
        #expect(name.hasPrefix("2026-08-29 "))
        #expect(name.hasSuffix(".png"))
    }

    @Test("Rename styles round-trip through Codable")
    func codableRoundTrip() throws {
        for style in [
            RenameStyle.keepOriginal,
            .datePrefix(field: .created),
            .sortableDate(field: .modified)
        ] {
            let data = try JSONEncoder().encode(style)
            #expect(try JSONDecoder().decode(RenameStyle.self, from: data) == style)
        }
    }

    @Test("A rule saved before renaming existed still decodes")
    func decodesRulesWithoutRenameStyle() throws {
        // Built by encoding a current rule and dropping the new key, so the
        // fixture cannot drift from the real encoding.
        let current = TidyRule(
            id: RuleID("custom.old"),
            name: "Old",
            destinationSubpath: "Finance",
            condition: .pathExtensionIn(["pdf"]),
            renameStyle: .datePrefix(field: .created)
        )
        let encoded = try JSONEncoder().encode(current)
        var fields = try #require(
            try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        fields.removeValue(forKey: "renameStyle")
        let legacy = try JSONSerialization.data(withJSONObject: fields)

        let rule = try JSONDecoder().decode(TidyRule.self, from: legacy)

        #expect(rule.renameStyle == .keepOriginal)
        #expect(rule.destinationSubpath == "Finance")
    }
}

@Suite("TidyPlanner — renaming")
struct TidyPlannerRenamingTests {
    private let planner = TidyPlanner()

    private func rule(_ style: RenameStyle) -> TidyRule {
        TidyRule(
            id: RuleID("custom.dated"),
            name: "Dated",
            destinationSubpath: "Filed",
            condition: .pathExtensionIn(["pdf"]),
            renameStyle: style
        )
    }

    @Test("A renaming rule moves the file under its new name")
    func planUsesRenamedFile() throws {
        let plan = planner.makePlan(
            candidates: [Fixture.file("Report.pdf", created: Date(timeIntervalSince1970: 1_788_000_000))],
            rules: RuleSet(custom: [rule(.datePrefix(field: .created))], builtIn: []),
            now: Fixture.now
        )

        let entry = try #require(plan.allEntries.first)
        #expect(entry.resolvedName.hasSuffix("Report.pdf"))
        #expect(entry.resolvedName != "Report.pdf")
        #expect(entry.wasRenamed)
    }

    /// A rule that moves nothing and only renames: the destination is where the
    /// file already is.
    private func renameInPlaceRule(_ style: RenameStyle) -> TidyRule {
        TidyRule(
            id: RuleID("custom.renameinplace"),
            name: "Renamed",
            destinationSubpath: "",
            condition: .pathExtensionIn(["pdf"]),
            renameStyle: style
        )
    }

    private var created: Date { Fixture.instant("2026-08-29T10:40:00Z") }

    private func file(_ path: String) -> FileCandidate {
        Fixture.file(path, created: created, modified: created)
    }

    @Test("A rule that renames a file where it stands is not called already in place")
    func renamesInPlace() throws {
        let plan = planner.makePlan(
            candidates: [file("Report.pdf")],
            rules: RuleSet(custom: [renameInPlaceRule(.datePrefix(field: .created))], builtIn: []),
            now: Fixture.now,
            calendar: Fixture.utc
        )

        let entry = try #require(plan.allEntries.first)
        #expect(plan.skipped.isEmpty)
        #expect(entry.destinationDirectory == "")
        #expect(entry.destinationRelativePath == "2026-08-29 Report.pdf")
        #expect(plan.operations().map(\.destinationRelativePath) == ["2026-08-29 Report.pdf"])
    }

    @Test("A rule with nowhere to move a file and no new name for it has nothing to do")
    func inPlaceWithoutRenamingIsSkipped() {
        let plan = planner.makePlan(
            candidates: [file("Report.pdf")],
            rules: RuleSet(custom: [renameInPlaceRule(.keepOriginal)], builtIn: []),
            now: Fixture.now,
            calendar: Fixture.utc
        )

        #expect(plan.groups.isEmpty)
        #expect(plan.skipped.map(\.reason) == [.alreadyInPlace])
    }

    @Test("A file already in its category folder is still renamed when the rule renames")
    func renamesInsideTheCategoryFolder() throws {
        var rule = renameInPlaceRule(.datePrefix(field: .created))
        rule.destinationSubpath = "Filed"

        let plan = planner.makePlan(
            candidates: [file("Filed/Report.pdf")],
            rules: RuleSet(custom: [rule], builtIn: []),
            options: TidyOptions(includesSubfolders: true),
            now: Fixture.now,
            calendar: Fixture.utc
        )

        let entry = try #require(plan.allEntries.first)
        #expect(entry.destinationDirectory == "Filed")
        #expect(entry.resolvedName == "2026-08-29 Report.pdf")
    }

    @Test("A file already carrying the name the rule would give it is left alone")
    func alreadyRenamedIsSkipped() {
        var rule = renameInPlaceRule(.datePrefix(field: .created))
        rule.destinationSubpath = "Filed"

        let plan = planner.makePlan(
            candidates: [file("Filed/2026-08-29 Report.pdf")],
            rules: RuleSet(custom: [rule], builtIn: []),
            options: TidyOptions(includesSubfolders: true),
            now: Fixture.now,
            calendar: Fixture.utc
        )

        #expect(plan.groups.isEmpty)
        #expect(plan.skipped.map(\.reason) == [.alreadyInPlace])
    }

    @Test("Conflict numbering applies to the new name, not the old one")
    func numberingFollowsTheNewName() throws {
        let created = Date(timeIntervalSince1970: 1_788_000_000)
        let renamed = RenameStyle.datePrefix(field: .created)
            .newName(for: Fixture.file("Report.pdf", created: created))

        let plan = planner.makePlan(
            candidates: [Fixture.file("Report.pdf", created: created)],
            rules: RuleSet(custom: [rule(.datePrefix(field: .created))], builtIn: []),
            inventory: DestinationInventory(namesByDirectory: ["Filed": [renamed]]),
            now: Fixture.now
        )

        let entry = try #require(plan.allEntries.first)
        #expect(entry.conflict == .existingFile)
        #expect(entry.resolvedName.contains(" 2."))
    }
}
