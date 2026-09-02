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
            "Screenshot 2026_08_30 10:15.png"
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
