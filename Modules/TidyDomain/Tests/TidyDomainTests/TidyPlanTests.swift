import Foundation
import Testing
@testable import TidyDomain

@Suite("PlanEntry — how a clash is resolved")
struct PlanEntryTests {
    private let photo = Fixture.file("photo.png", type: Fixture.UTI.png)
    private let seen = FileFingerprint(size: 42, modifiedAt: Fixture.now)

    private func entry(
        conflict: ConflictKind?,
        resolution: ConflictResolution = .keepBoth,
        directory: String = "Images",
        replacing: FileFingerprint? = nil
    ) -> PlanEntry {
        PlanEntry(
            candidate: photo,
            ruleID: KindRules.images.id,
            destinationDirectory: directory,
            intendedName: "photo.png",
            numberedName: conflict == nil ? nil : "photo 2.png",
            conflict: conflict,
            resolution: resolution,
            replacing: replacing
        )
    }

    @Test(
        "Replace is only ever a resolution for a file that was there before the tidy",
        arguments: [
            (ConflictKind?.none, ConflictResolution.keepBoth),
            (.planCollision, .keepBoth),
            (.existingFile, .replace)
        ]
    )
    func replaceNeedsAnExistingFile(conflict: ConflictKind?, expected: ConflictResolution) {
        #expect(entry(conflict: conflict, resolution: .replace).resolution == expected)
    }

    @Test("Choosing Replace where it is not offered changes nothing")
    func replaceIsIgnoredWhereNotOffered() {
        var collision = entry(conflict: .planCollision)

        collision.setResolution(.replace)

        #expect(collision.resolution == .keepBoth)
        #expect(collision.resolvedName == "photo 2.png")
    }

    @Test("Skip can be chosen for any entry, clash or not")
    func skipIsAlwaysAvailable() {
        for conflict in [ConflictKind?.none, .planCollision, .existingFile] {
            var candidate = entry(conflict: conflict)
            candidate.setResolution(.skip)
            #expect(candidate.resolution == .skip)
        }
    }

    @Test("Without a clash the numbered name is the intended one")
    func noClashMeansNoNumber() {
        let plain = entry(conflict: nil)

        #expect(plain.numberedName == "photo.png")
        #expect(plain.resolvedName == "photo.png")
        #expect(!plain.wasRenamed)
    }

    @Test("A replacing entry keeps the name it arrived with")
    func replaceIsNotARename() {
        let replacing = entry(conflict: .existingFile, resolution: .replace)

        #expect(replacing.resolvedName == "photo.png")
        #expect(!replacing.wasRenamed)
        #expect(replacing.destinationRelativePath == "Images/photo.png")
    }

    @Test("A file renamed where it stands has a path of its name alone")
    func emptyDirectoryIsTheRoot() {
        let inPlace = entry(conflict: .existingFile, directory: "")

        #expect(inPlace.destinationRelativePath == "photo 2.png")
    }

    @Test("Only a replace carries the fingerprint of what it replaces")
    func onlyReplaceCarriesTheFingerprint() throws {
        var plan = TidyPlan(groups: [
            PlanGroup(
                ruleID: KindRules.images.id,
                title: "Images",
                entries: [entry(conflict: .existingFile, replacing: seen)]
            )
        ])

        // Keep Both writes to a free name: there is nothing there to vouch for.
        #expect(try #require(plan.operations().first).expectedAtDestination == nil)

        plan.setResolution(.replace, entryID: "photo.png")

        #expect(try #require(plan.operations().first).expectedAtDestination == seen)
    }
}

@Suite("PlanGroup — the files headed for one folder")
struct PlanGroupTests {
    private func entry(_ name: String, rule: RuleID, selected: Bool = true) -> PlanEntry {
        PlanEntry(
            candidate: Fixture.file(name),
            ruleID: rule,
            destinationDirectory: "PDFs",
            intendedName: name,
            isSelected: selected
        )
    }

    private let invoices = RuleID("custom.invoices")

    @Test("A group is identified by the first rule that fills it")
    func idIsTheLeadingRule() {
        var group = PlanGroup(ruleID: invoices, title: "Invoices", entries: [])
        group.absorb(ruleID: KindRules.pdfs.id, name: "PDFs", entries: [])

        #expect(group.id == invoices)
    }

    @Test("Only ticked entries that are not skipped are moving")
    func movingEntriesLeaveOutUnticksAndSkips() {
        var group = PlanGroup(
            ruleID: invoices,
            title: "Invoices",
            entries: [
                entry("a.pdf", rule: invoices),
                entry("b.pdf", rule: invoices, selected: false),
                entry("c.pdf", rule: invoices)
            ]
        )
        group.entries[2].setResolution(.skip)

        #expect(group.selectedEntries.map(\.candidate.name) == ["a.pdf", "c.pdf"])
        #expect(group.movingEntries.map(\.candidate.name) == ["a.pdf"])
    }

    @Test("A group one rule filled does not name the rule beside each file")
    func singleRuleGroupNamesNoRule() {
        let group = PlanGroup(ruleID: invoices, title: "Invoices", entries: [entry("a.pdf", rule: invoices)])

        #expect(group.ruleName(of: group.entries[0]) == nil)
    }

    @Test("A group several rules filled names the rule that took each file")
    func sharedGroupNamesEachFilesRule() {
        var group = PlanGroup(ruleID: invoices, title: "Invoices", entries: [entry("a.pdf", rule: invoices)])
        group.absorb(ruleID: KindRules.pdfs.id, name: "PDFs", entries: [entry("b.pdf", rule: KindRules.pdfs.id)])

        #expect(group.entries.map { group.ruleName(of: $0) } == ["Invoices", "PDFs"])
    }

    @Test("Two rules of one name make one name in the heading, and both stay listed")
    func sameNameIsNotRepeated() {
        var group = PlanGroup(ruleID: invoices, title: "PDFs", entries: [])
        group.absorb(ruleID: KindRules.pdfs.id, name: "PDFs", entries: [])

        #expect(group.title == "PDFs")
        #expect(group.ruleIDs == [invoices, KindRules.pdfs.id])
        #expect(group.rules.map(\.id) == [invoices, KindRules.pdfs.id])
    }

    @Test("A group with no entries has no destination to name")
    func emptyGroupHasNoDestination() {
        let group = PlanGroup(ruleID: invoices, title: "Invoices", entries: [])

        #expect(group.destinationDirectories.isEmpty)
        #expect(group.destinationDirectory == nil)
    }
}

@Suite("TidyPlan — what the preview counts and changes")
struct TidyPlanTests {
    private func plan() -> TidyPlan {
        TidyPlanner().makePlan(
            candidates: [
                Fixture.file("a.png", type: Fixture.UTI.png),
                Fixture.file("b.png", type: Fixture.UTI.png),
                Fixture.file("clip.mp4", type: Fixture.UTI.movie),
                Fixture.file("mystery.xyzzy", type: Fixture.UTI.unknown),
                Fixture.file(".hidden.png", type: Fixture.UTI.png, isHidden: true)
            ],
            rules: RuleSet(),
            now: Fixture.now
        )
    }

    @Test("Every file the scan saw is accounted for exactly once")
    func allCandidatesCoversTheScan() {
        let plan = plan()

        #expect(plan.allCandidates.count == plan.candidateCount)
        #expect(
            Set(plan.allCandidates.map(\.relativePath))
                == ["a.png", "b.png", "clip.mp4", "mystery.xyzzy", ".hidden.png"]
        )
    }

    @Test("A skipped file is known by its path")
    func skippedEntryIsIdentifiedByPath() throws {
        let skipped = try #require(plan().skipped.first)

        #expect(skipped.id == ".hidden.png")
        #expect(skipped.reason == .excluded)
    }

    @Test("A folder only a deselected file was headed for is not counted")
    func destinationFolderCountFollowsTheTicks() {
        var plan = plan()
        #expect(plan.destinationFolderCount == 2)

        plan.setSelected(false, entryID: "clip.mp4")

        #expect(plan.destinationFolderCount == 1)
    }

    @Test("A group can be ticked again after it was cleared")
    func groupCanBeReselected() {
        var plan = plan()

        plan.setSelected(false, groupID: KindRules.images.id)
        #expect(plan.movingCount == 1)
        plan.setSelected(true, groupID: KindRules.images.id)

        #expect(plan.movingCount == 3)
    }

    @Test("Changes aimed at a file the plan does not hold change nothing")
    func unknownIDsAreIgnored() {
        let original = plan()
        var changed = original

        changed.setSelected(false, entryID: "not-there.png")
        changed.setResolution(.skip, entryID: "not-there.png")
        changed.setSelected(false, groupID: RuleID("no.such.rule"))

        #expect(changed == original)
    }

    @Test("Operations come out in the order the preview lists the files")
    func operationsFollowThePreview() {
        #expect(plan().operations().map(\.sourceRelativePath) == ["a.png", "b.png", "clip.mp4"])
    }

    @Test("A plan survives a round trip through storage unchanged")
    func codableRoundTrip() throws {
        var original = TidyPlanner().makePlan(
            candidates: [
                Fixture.file("invoice.txt", type: Fixture.UTI.plainText),
                Fixture.file("report.pdf", type: Fixture.UTI.pdf),
                Fixture.file("App.xcodeproj", isPackage: true, isDirectory: true)
            ],
            rules: RuleSet(custom: [
                TidyRule(
                    id: RuleID("custom.invoices"),
                    name: "Invoices",
                    destinationSubpath: "PDFs",
                    condition: .nameContains("invoice")
                )
            ]),
            inventory: DestinationInventory(namesByDirectory: ["PDFs": ["report.pdf"]]),
            unreadableItems: ["Locked"],
            now: Fixture.now
        )
        original.setSelected(false, entryID: "invoice.txt")

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TidyPlan.self, from: data)

        #expect(decoded == original)
        // The private bookkeeping behind a shared heading comes back too.
        let group = try #require(decoded.groups.first)
        #expect(group.entries.map { group.ruleName(of: $0) } == ["Invoices", KindRules.pdfs.name])
    }
}
