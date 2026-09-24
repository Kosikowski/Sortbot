import Foundation
import Testing
@testable import TidyDomain

@Suite("TidyPlanner")
struct TidyPlannerTests {
    private let planner = TidyPlanner()

    private func plan(
        _ candidates: [FileCandidate],
        rules: RuleSet = RuleSet(),
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        inventory: DestinationInventory = .empty
    ) -> TidyPlan {
        planner.makePlan(
            candidates: candidates,
            rules: rules,
            exclusions: exclusions,
            options: options,
            inventory: inventory,
            now: Fixture.now
        )
    }

    // MARK: Grouping

    @Test("Matching files are grouped by rule, in rule order")
    func groupsFollowRuleOrder() {
        let result = plan([
            Fixture.file("notes.txt", type: Fixture.UTI.plainText),
            Fixture.file("photo.png", type: Fixture.UTI.png),
            Fixture.file("clip.mp4", type: Fixture.UTI.movie)
        ])

        #expect(result.groups.map(\.title) == ["Images", "Videos", "Documents"])
        #expect(
            result.groups.compactMap(\.destinationDirectory)
                == ["Images", "Videos", "Documents"]
        )
    }

    @Test("Rules that file into one folder share one group, led by the first")
    func rulesSharingAFolderShareAGroup() throws {
        let invoices = TidyRule(
            id: RuleID("custom.invoices"),
            name: "Invoices",
            destinationSubpath: "pdfs",
            condition: .nameContains("invoice")
        )
        let result = plan(
            [
                Fixture.file("invoice.txt", type: Fixture.UTI.plainText),
                Fixture.file("report.pdf", type: Fixture.UTI.pdf)
            ],
            rules: RuleSet(custom: [invoices])
        )

        let group = try #require(result.groups.first)
        #expect(result.groups.count == 1)
        #expect(group.ruleID == invoices.id)
        #expect(group.ruleIDs == [invoices.id, KindRules.pdfs.id])
        #expect(group.title.contains("Invoices") && group.title.contains("PDFs"))
        #expect(group.entries.map(\.candidate.name) == ["invoice.txt", "report.pdf"])
        // Each file still knows which rule took it.
        #expect(group.entries.map(\.ruleID) == [invoices.id, KindRules.pdfs.id])
    }

    @Test("A group lists the rules that filled it, never a suggestion's stand-in")
    func groupRulesSkipSuggestions() {
        var group = PlanGroup(ruleID: RuleID("custom.invoices"), title: "Invoices", entries: [])
        group.absorb(ruleID: KindRules.pdfs.id, name: "PDFs", entries: [])
        let accepted = PlanGroup(
            ruleID: RuleID(TidyPlanner.suggestionIDPrefix + "Finance"), title: "Finance", entries: []
        )

        #expect(group.rules.map(\.name) == ["Invoices", "PDFs"])
        #expect(accepted.rules.isEmpty)
    }

    @Test("A rule that renames in place keeps a group of its own")
    func renamingInPlaceIsNotMerged() {
        let first = TidyRule(
            id: RuleID("custom.a"), name: "A", destinationSubpath: "",
            condition: .nameContains("a"), renameStyle: .datePrefix(field: .created)
        )
        let second = TidyRule(
            id: RuleID("custom.b"), name: "B", destinationSubpath: "",
            condition: .nameContains("b"), renameStyle: .datePrefix(field: .created)
        )
        #expect(TidyPlanner.groupingFolder(of: first) == nil)
        #expect(TidyPlanner.groupingFolder(of: second) == nil)
    }

    @Test("Every entry lands in its rule's destination with its original name")
    func entryDestinations() throws {
        let result = plan([Fixture.file("photo.png", type: Fixture.UTI.png)])
        let entry = try #require(result.groups.first?.entries.first)

        #expect(entry.destinationRelativePath == "Images/photo.png")
        #expect(entry.isSelected)
        #expect(entry.conflict == nil)
        #expect(!entry.wasRenamed)
    }

    @Test("Unmatched files are reported as unsorted and never moved")
    func unsorted() {
        let result = plan([Fixture.file("mystery.xyzzy", type: Fixture.UTI.unknown)])

        #expect(result.groups.isEmpty)
        #expect(result.unsorted.map(\.name) == ["mystery.xyzzy"])
        #expect(result.operations().isEmpty)
    }

    // MARK: Skipping

    @Test("Excluded files are skipped with a reason rather than silently dropped")
    func excludedFilesAreReported() {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            exclusions: ExclusionPolicy(ignoredRelativePaths: ["photo.png"])
        )

        #expect(result.groups.isEmpty)
        #expect(result.skipped.map(\.reason) == [.excluded])
    }

    @Test("Dataless files are skipped by default and moved when the user opts in")
    func datalessPolicy() {
        let cloudFile = Fixture.file("photo.png", type: Fixture.UTI.png, cloudStatus: .dataless)

        let skipped = plan([cloudFile])
        #expect(skipped.skipped.map(\.reason) == [.dataless])
        #expect(skipped.groups.isEmpty)

        let downloading = plan([cloudFile], options: TidyOptions(datalessPolicy: .download))
        #expect(downloading.skipped.isEmpty)
        #expect(downloading.movingCount == 1)
    }

    @Test("A file already in its category folder is left alone, not churned")
    func alreadyInPlace() {
        let result = plan(
            [Fixture.file("Images/photo.png", type: Fixture.UTI.png)],
            options: TidyOptions(includesSubfolders: true)
        )

        #expect(result.groups.isEmpty)
        #expect(result.skipped.map(\.reason) == [.alreadyInPlace])
    }

    // MARK: Traversal options

    @Test("Files in subfolders are ignored unless recursion is enabled")
    func subfolderRecursion() {
        let nested = Fixture.file("nested/photo.png", type: Fixture.UTI.png)

        #expect(plan([nested]).candidateCount == 0)
        #expect(plan([nested], options: TidyOptions(includesSubfolders: true)).movingCount == 1)
    }

    @Test("Plain folders are left alone by default; packages are always movable")
    func foldersAndPackages() {
        let folder = Fixture.folder("Projects")
        let app = Fixture.file(
            "Tool.app",
            type: Fixture.UTI.application,
            isPackage: true,
            isDirectory: true
        )

        let standard = plan([folder, app])
        #expect(standard.movingCount == 1)
        #expect(standard.groups.first?.title == "Apps")

        let movingFolders = plan([folder, app], options: TidyOptions(movesFolders: true))
        #expect(movingFolders.candidateCount == 2)
    }

    // MARK: Conflicts

    @Test("A name taken at the destination is renamed and flagged")
    func existingFileConflict() throws {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )
        let entry = try #require(result.groups.first?.entries.first)

        #expect(entry.resolvedName == "photo 2.png")
        #expect(entry.conflict == .existingFile)
        #expect(entry.wasRenamed)
    }

    @Test("Two files claiming one name in the same plan cannot collide")
    func inPlanCollision() {
        let result = plan([
            Fixture.file("a/photo.png", type: Fixture.UTI.png),
            Fixture.file("b/photo.png", type: Fixture.UTI.png)
        ], options: TidyOptions(includesSubfolders: true))

        let names = result.groups.flatMap(\.entries).map(\.resolvedName)
        #expect(names == ["photo.png", "photo 2.png"])
        #expect(Set(names).count == 2)
    }

    @Test("The replace policy keeps the original name")
    func replacePolicy() throws {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            options: TidyOptions(defaultConflictResolution: .replace),
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )
        let entry = try #require(result.groups.first?.entries.first)

        #expect(entry.resolvedName == "photo.png")
        #expect(entry.resolution == .replace)
    }

    @Test("An entry resolved as skip is not counted as if it were moving")
    func skipPolicyProducesNoOperation() {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            options: TidyOptions(defaultConflictResolution: .skip),
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        // It stays ticked, so the user can see it was considered...
        #expect(result.selectedEntries.count == 1)
        // ...but the promise the button makes must match what happens.
        #expect(result.movingCount == 0)
        #expect(result.destinationFolderCount == 0)
        #expect(result.operations().isEmpty)
    }

    @Test("A mixed plan counts only the files that will really move")
    func skipDoesNotInflateTheCount() {
        var result = plan([
            Fixture.file("a.png", type: Fixture.UTI.png),
            Fixture.file("b.png", type: Fixture.UTI.png)
        ])
        #expect(result.movingCount == 2)

        result.setResolution(.skip, entryID: "a.png")

        #expect(result.movingCount == 1)
        #expect(result.operations().map(\.sourceRelativePath) == ["b.png"])
    }

    // MARK: Destination prefix

    @Test("A destination prefix nests every category folder beneath it")
    func destinationPrefix() {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            options: TidyOptions(destinationPrefix: "Tidied 2026-09-02")
        )

        #expect(
            result.groups.first?.entries.first?.destinationRelativePath
                == "Tidied 2026-09-02/Images/photo.png"
        )
    }

    // MARK: Selection and operations

    @Test("Deselecting an entry removes it from the operations and the counts")
    func deselectEntry() {
        var result = plan([
            Fixture.file("a.png", type: Fixture.UTI.png),
            Fixture.file("b.png", type: Fixture.UTI.png)
        ])
        #expect(result.movingCount == 2)

        result.setSelected(false, entryID: "a.png")

        #expect(result.movingCount == 1)
        #expect(result.operations().map(\.sourceRelativePath) == ["b.png"])
    }

    @Test("Deselecting a group clears all of its entries")
    func deselectGroup() {
        var result = plan([
            Fixture.file("a.png", type: Fixture.UTI.png),
            Fixture.file("notes.txt", type: Fixture.UTI.plainText)
        ])

        result.setSelected(false, groupID: RuleID("builtin.images"))

        #expect(result.movingCount == 1)
        #expect(result.operations().map(\.sourceRelativePath) == ["notes.txt"])
    }

    @Test("Choosing Replace in the preview aims the file at the name it would replace")
    func changeResolutionToReplace() throws {
        var result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        result.setResolution(.replace, entryID: "photo.png")

        let operation = try #require(result.operations().first)
        #expect(operation.resolution == .replace)
        #expect(operation.destinationRelativePath == "Images/photo.png")
    }

    @Test("Choosing Keep Both under a Replace default numbers the file instead of failing")
    func changeResolutionToKeepBoth() throws {
        var result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            options: TidyOptions(defaultConflictResolution: .replace),
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        result.setResolution(.keepBoth, entryID: "photo.png")

        let operation = try #require(result.operations().first)
        #expect(operation.resolution == .keepBoth)
        #expect(operation.destinationRelativePath == "Images/photo 2.png")
    }

    @Test("The name Keep Both would use is held even while the entry is set to replace")
    func numberedNameIsReserved() {
        var result = plan(
            [
                Fixture.file("photo.png", type: Fixture.UTI.png),
                Fixture.file("sub/photo 2.png", type: Fixture.UTI.png)
            ],
            options: TidyOptions(includesSubfolders: true, defaultConflictResolution: .replace),
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )
        result.setResolution(.keepBoth, entryID: "photo.png")

        let destinations = result.operations().map(\.destinationRelativePath)
        #expect(Set(destinations).count == destinations.count)
    }

    @Test("Two files in one plan never replace each other, whatever the default")
    func planCollisionNeverReplaces() {
        let result = plan(
            [
                Fixture.file("a/photo.png", type: Fixture.UTI.png),
                Fixture.file("b/photo.png", type: Fixture.UTI.png)
            ],
            options: TidyOptions(includesSubfolders: true, defaultConflictResolution: .replace)
        )

        let operations = result.operations()
        #expect(
            Set(operations.map(\.destinationRelativePath))
                == ["Images/photo.png", "Images/photo 2.png"]
        )
        #expect(!operations.contains { $0.resolution == .replace })
    }

    @Test("Replace cannot be chosen for a clash inside the plan")
    func planCollisionRefusesReplace() throws {
        var result = plan(
            [
                Fixture.file("a/photo.png", type: Fixture.UTI.png),
                Fixture.file("b/photo.png", type: Fixture.UTI.png)
            ],
            options: TidyOptions(includesSubfolders: true)
        )
        let second = try #require(result.allEntries.first { $0.conflict == .planCollision })
        #expect(!second.offersReplace)

        result.setResolution(.replace, entryID: second.id)

        let after = try #require(result.allEntries.first { $0.id == second.id })
        #expect(after.resolution == .keepBoth)
        #expect(after.resolvedName == "photo 2.png")
    }

    /// The shipped example strips the time as well as the date, so two
    /// screenshots from one day want one name.
    @Test("Two screenshots from one day both survive the dated example under Replace")
    func sameDayScreenshotsSurviveReplace() {
        var rule = ExampleRules.datedScreenshots
        rule.isEnabled = true
        let result = plan(
            [
                Fixture.file("Screenshot 2026-09-22 at 10.15.44.png", type: Fixture.UTI.png),
                Fixture.file("Screenshot 2026-09-22 at 16.02.10.png", type: Fixture.UTI.png)
            ],
            rules: RuleSet(custom: [rule]),
            options: TidyOptions(defaultConflictResolution: .replace)
        )

        let destinations = result.operations().map(\.destinationRelativePath)
        #expect(destinations.count == 2)
        #expect(Set(destinations).count == 2)
    }

    @Test("A replace carries what the preview saw at the destination")
    func replaceCarriesFingerprint() throws {
        let seen = FileFingerprint(size: 42, modifiedAt: Fixture.now)
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            options: TidyOptions(defaultConflictResolution: .replace),
            inventory: DestinationInventory(
                namesByDirectory: ["Images": ["photo.png"]],
                fingerprints: ["Images": ["photo.png": seen]]
            )
        )

        let operation = try #require(result.operations().first)
        #expect(operation.expectedAtDestination == seen)
    }

    @Test("A file already in a category folder spelt in another case is left alone")
    func alreadyInPlaceIgnoresFolderCase() {
        let result = plan(
            [Fixture.file("images/photo.png", type: Fixture.UTI.png)],
            options: TidyOptions(includesSubfolders: true),
            inventory: DestinationInventory(
                namesByDirectory: ["Images": ["photo.png"], "images": ["photo.png"]]
            )
        )

        #expect(result.operations().isEmpty)
        #expect(result.skipped.map(\.reason) == [.alreadyInPlace])
    }

    @Test("Operations mirror the previewed destinations exactly")
    func operationsMirrorPreview() {
        let result = plan([
            Fixture.file("photo.png", type: Fixture.UTI.png),
            Fixture.file("clip.mp4", type: Fixture.UTI.movie)
        ])

        let operations = result.operations()
        #expect(operations.count == 2)
        for operation in operations {
            let entry = result.allEntries.first { $0.candidate.relativePath == operation.sourceRelativePath }
            #expect(entry?.destinationRelativePath == operation.destinationRelativePath)
        }
    }

    // MARK: Summary figures

    @Test("Summary counts describe the whole scan, not just the movable part")
    func summaryCounts() {
        let result = plan([
            Fixture.file("a.png", type: Fixture.UTI.png),
            Fixture.file("b.png", type: Fixture.UTI.png),
            Fixture.file("notes.txt", type: Fixture.UTI.plainText),
            Fixture.file("mystery.xyzzy", type: Fixture.UTI.unknown),
            Fixture.file("cloud.png", type: Fixture.UTI.png, cloudStatus: .dataless)
        ])

        #expect(result.movingCount == 3)
        #expect(result.unsorted.count == 1)
        #expect(result.skipped.count == 1)
        #expect(result.candidateCount == 5)
        #expect(result.destinationFolderCount == 2)
    }

    @Test("An empty folder produces an empty plan")
    func emptyInput() {
        let result = plan([])

        #expect(result.groups.isEmpty)
        #expect(result.candidateCount == 0)
        #expect(result.operations().isEmpty)
    }

    @Test("Planning is deterministic for the same inputs")
    func deterministic() {
        let candidates = [
            Fixture.file("a.png", type: Fixture.UTI.png),
            Fixture.file("b.pdf", type: Fixture.UTI.pdf),
            Fixture.file("c.txt", type: Fixture.UTI.plainText)
        ]
        #expect(plan(candidates) == plan(candidates))
    }
}

@Suite("TidyPlanner — traversal scope")
struct TidyPlannerScopeTests {
    @Test("A nested folder is out of scope unless recursion is on, even when folders move")
    func nestedFolderRespectsRecursionSetting() {
        let planner = TidyPlanner()
        let nested = Fixture.folder("Projects/Archive")

        let withoutRecursion = planner.makePlan(
            candidates: [nested],
            rules: RuleSet(),
            options: TidyOptions(movesFolders: true),
            now: Fixture.now
        )
        #expect(withoutRecursion.candidateCount == 0)

        let withRecursion = planner.makePlan(
            candidates: [nested],
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true, movesFolders: true),
            now: Fixture.now
        )
        #expect(withRecursion.candidateCount == 1)
    }
}

@Suite("TidyPlanner — conflicts and cloud state")
struct TidyPlannerConflictTests {
    private let planner = TidyPlanner()

    private func plan(
        _ candidates: [FileCandidate],
        options: TidyOptions = .standard,
        inventory: DestinationInventory = .empty
    ) -> TidyPlan {
        planner.makePlan(
            candidates: candidates,
            rules: RuleSet(),
            options: options,
            inventory: inventory,
            now: Fixture.now
        )
    }

    @Test("A clash with a file already there is reported as exactly that")
    func existingFileConflictIsLabelled() throws {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        #expect(try #require(result.allEntries.first).conflict == .existingFile)
    }

    @Test("A clash with another file in the same plan is not called a pre-existing file")
    func planCollisionIsLabelled() throws {
        let result = plan([
            Fixture.file("a/photo.png", type: Fixture.UTI.png),
            Fixture.file("b/photo.png", type: Fixture.UTI.png)
        ], options: TidyOptions(includesSubfolders: true))

        let entries = result.allEntries
        #expect(entries.count == 2)
        #expect(entries[0].conflict == nil)
        // The second file loses the name to the first — which is not the same
        // thing as the folder already containing it.
        #expect(entries[1].conflict == .planCollision)
    }

    @Test("A file still downloading is left alone, like one never downloaded")
    func downloadingFilesAreSkipped() {
        let downloading = Fixture.file(
            "photo.png",
            type: Fixture.UTI.png,
            cloudStatus: .downloading
        )

        let result = plan([downloading])

        #expect(result.skipped.map(\.reason) == [.dataless])
        #expect(result.movingCount == 0)
    }
}

@Suite("TidyPlanner — one group per rule")
struct TidyPlannerIdentityTests {
    private let planner = TidyPlanner()

    private func rule(_ id: String, destination: String) -> TidyRule {
        TidyRule(
            id: RuleID(id),
            name: destination,
            destinationSubpath: destination,
            condition: .pathExtensionIn(["pdf"])
        )
    }

    @Test("A rule set carrying one id twice cannot file a file twice")
    func duplicateRuleIDsFileOnce() {
        let plan = planner.makePlan(
            candidates: [
                Fixture.file("invoice.pdf", type: Fixture.UTI.pdf),
                Fixture.file("receipt.pdf", type: Fixture.UTI.pdf)
            ],
            rules: RuleSet(
                custom: [
                    rule("custom.dup", destination: "Finance"),
                    rule("custom.dup", destination: "Legal")
                ],
                builtIn: []
            ),
            now: Fixture.now
        )

        #expect(plan.groups.count == 1)
        #expect(plan.movingCount == 2)
        #expect(
            plan.operations().map(\.destinationRelativePath)
                == ["Finance/invoice.pdf", "Finance/receipt.pdf"]
        )
    }

    @Test("A rule answering to a suggestion's id does not republish its group")
    func suggestionIdentityCollision() {
        // The stand-in rule for an accepted suggestion is keyed by destination,
        // so a stored rule can end up sharing its id — and the entries are keyed
        // by id, so the group must still be published once.
        let impostor = TidyRule(
            id: RuleID("suggestion.Finance"),
            name: "Impostor",
            destinationSubpath: "Finance",
            condition: .all([])
        )

        let plan = planner.makePlan(
            candidates: [Fixture.file("invoice.pdf", type: Fixture.UTI.pdf)],
            rules: RuleSet(custom: [impostor], builtIn: []),
            acceptedSuggestions: ["invoice.pdf": "Finance"],
            now: Fixture.now
        )

        #expect(plan.groups.count == 1)
        #expect(plan.operations().map(\.sourceRelativePath) == ["invoice.pdf"])
    }
}

@Suite("TidyPlanner — the calendar it is given")
struct TidyPlannerCalendarTests {
    private let planner = TidyPlanner()

    /// Half an hour before midnight UTC on the last day of August — which is
    /// already September in Warsaw. A plan that consulted the machine's calendar
    /// would file this file differently on two machines.
    private let lateOnTheLastOfAugust = Fixture.instant("2026-08-31T23:30:00Z")

    private func rules(
        _ style: DestinationStyle,
        renameStyle: RenameStyle = .keepOriginal
    ) -> RuleSet {
        RuleSet(
            custom: [
                TidyRule(
                    id: RuleID("custom.archive"),
                    name: "Archive",
                    destinationSubpath: "Archive",
                    condition: .all([]),
                    renameStyle: renameStyle,
                    destinationStyle: style
                )
            ],
            builtIn: []
        )
    }

    private var candidate: FileCandidate {
        Fixture.file(
            "notes.txt",
            created: lateOnTheLastOfAugust,
            modified: lateOnTheLastOfAugust
        )
    }

    private func directory(in calendar: Calendar) -> String? {
        planner.makePlan(
            candidates: [candidate],
            rules: rules(.dated(field: .modified, granularity: .month)),
            now: Fixture.now,
            calendar: calendar
        )
        .allEntries.first?.destinationDirectory
    }

    @Test("A dated destination is dated in the given calendar, not the machine's")
    func datedDestinationFollowsTheCalendar() {
        #expect(directory(in: Fixture.utc) == "Archive/2026-08")
        #expect(directory(in: Fixture.warsaw) == "Archive/2026-09")
    }

    @Test("A date rename is stamped in the given calendar")
    func renameFollowsTheCalendar() {
        func name(in calendar: Calendar) -> String? {
            planner.makePlan(
                candidates: [candidate],
                rules: rules(.fixed, renameStyle: .datePrefix(field: .modified)),
                now: Fixture.now,
                calendar: calendar
            )
            .allEntries.first?.resolvedName
        }

        #expect(name(in: Fixture.utc) == "2026-08-31 notes.txt")
        #expect(name(in: Fixture.warsaw) == "2026-09-01 notes.txt")
    }

    @Test("The directories to inventory are dated in that same calendar")
    func inventoriedDirectoriesFollowTheCalendar() {
        func directories(in calendar: Calendar) -> [String] {
            planner.destinationDirectories(
                candidates: [candidate],
                rules: rules(.dated(field: .modified, granularity: .month)),
                now: Fixture.now,
                calendar: calendar
            )
        }

        // The two passes must agree: a directory the inventory missed is a
        // collision nobody sees until the move fails.
        #expect(directories(in: Fixture.utc) == ["Archive/2026-08"])
        #expect(directories(in: Fixture.warsaw) == ["Archive/2026-09"])
        #expect(directories(in: Fixture.utc) == [directory(in: Fixture.utc)])
    }
}
