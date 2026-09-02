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
        #expect(result.groups.map(\.destinationDirectory) == ["Images", "Videos", "Documents"])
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

    @Test("Changing an entry's resolution is reflected in its operation")
    func changeResolution() {
        var result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        result.setResolution(.replace, entryID: "photo.png")

        #expect(result.operations().first?.resolution == .replace)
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

        #expect(result.isEmpty)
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
