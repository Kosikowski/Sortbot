import Foundation
import Testing
@testable import TidyDomain

/// What a plan makes of folders with subfolders included: what is inside a
/// folder left alone, what is inside a folder that moves, and a folder with
/// nowhere to go that is not itself.
@Suite("TidyPlanner — folders and what is inside them")
struct FolderSubtreePlanningTests {
    private let planner = TidyPlanner()

    private func plan(
        _ candidates: [FileCandidate],
        rules: RuleSet = RuleSet(),
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = TidyOptions(includesSubfolders: true)
    ) -> TidyPlan {
        planner.makePlan(
            candidates: candidates,
            rules: rules,
            exclusions: exclusions,
            options: options,
            now: Fixture.now
        )
    }

    private func moving(_ plan: TidyPlan) -> [String] {
        plan.movingEntries.map(\.candidate.relativePath).sorted()
    }

    private func png(_ path: String) -> FileCandidate {
        Fixture.file(path, type: Fixture.UTI.png)
    }

    private func folder(_ path: String, isHidden: Bool = false, tags: [String] = []) -> FileCandidate {
        Fixture.file(path, isDirectory: true, isHidden: isHidden, tags: tags)
    }

    // MARK: Inside a folder left alone

    @Test("Nothing inside a hidden folder is planned, though the files in it are not hidden themselves")
    func insideHiddenFolder() {
        let result = plan([
            folder(".git", isHidden: true),
            png(".git/objects/ab/cdef.png"),
            png("photo.png")
        ])

        #expect(moving(result) == ["photo.png"])
        // Said as left alone. The folder itself is not a candidate at all
        // unless folders are being moved.
        #expect(result.skipped.map(\.candidate.relativePath) == [".git/objects/ab/cdef.png"])
        #expect(result.skipped.first?.reason == .excluded)
    }

    @Test("A dot-folder's contents are left alone even when the scan never handed over the folder")
    func insideDotFolderByPath() {
        let result = plan([png(".venv/lib/site-packages/logo.png"), png(".vscode/icon.png"), png("a.png")])

        #expect(moving(result) == ["a.png"])
    }

    @Test("Someone who chose to tidy hidden files gets the contents of hidden folders too")
    func hiddenAllowed() {
        let result = plan(
            [folder(".git", isHidden: true), png(".git/objects/x.png")],
            exclusions: ExclusionPolicy(skipsHiddenFiles: false)
        )

        #expect(moving(result) == [".git/objects/x.png"])
    }

    @Test("Nothing inside a folder left out by a name pattern is planned")
    func insideGlobExcludedFolder() {
        let result = plan(
            [folder("site/node_modules"), png("site/node_modules/pkg/logo.png"), png("site/hero.png")],
            exclusions: ExclusionPolicy(ignoredNameGlobs: ["node_modules"])
        )

        #expect(moving(result) == ["site/hero.png"])
    }

    @Test("Nothing inside a folder carrying the pinned tag is planned")
    func insideTaggedFolder() {
        let result = plan(
            [folder("Keep Me", tags: ["Keep"]), png("Keep Me/a.png"), png("Keep Me/inner/b.png"), png("c.png")],
            exclusions: ExclusionPolicy(pinnedTag: "keep")
        )

        #expect(moving(result) == ["c.png"])
    }

    // MARK: Inside a folder that moves

    @Test("A folder that moves takes its contents with it; they are not planned again on their own")
    func insideMovingFolder() {
        let sweep = RuleSet(custom: [KindRules.desktopArchive()], builtIn: [])
        let result = plan(
            [folder("Sub"), png("Sub/a.png"), png("Sub/inner/b.png"), png("loose.png")],
            rules: sweep,
            options: TidyOptions(includesSubfolders: true, movesFolders: true)
        )

        #expect(moving(result) == ["Sub", "loose.png"])
    }

    @Test("The archive sweep does not plan the archive into itself, and leaves what is already archived")
    func sweepLeavesItsOwnArchive() throws {
        let sweep = RuleSet(custom: [KindRules.desktopArchive()], builtIn: [])
        let archived = Fixture.file("Desktop Archive/2027-01/old.txt", modified: Fixture.instant("2027-01-15T12:00:00Z"))
        let month = KindRules.desktopArchive().destinationDirectory(for: archived, calendar: .current)
        let alreadyThere = Fixture.file("\(month)/old.txt", modified: archived.modifiedAt)

        let result = plan(
            [folder("Desktop Archive"), alreadyThere, png("new.png")],
            rules: sweep,
            options: TidyOptions(includesSubfolders: true, movesFolders: true)
        )

        #expect(!moving(result).contains("Desktop Archive"))
        #expect(!moving(result).contains(alreadyThere.relativePath))
        #expect(moving(result).contains("new.png"))
        let archive = try #require(result.skipped.first { $0.candidate.relativePath == "Desktop Archive" })
        #expect(archive.reason == .alreadyInPlace)
    }

    @Test("A folder holding another folder being filed into stays put; one beside it moves")
    func folderHoldingANestedDestination() throws {
        let sweep = RuleSet(custom: [KindRules.desktopArchive()], builtIn: [])
        let result = planner.makePlan(
            candidates: [folder("Projects"), folder("Other"), png("loose.png")],
            rules: sweep,
            options: TidyOptions(includesSubfolders: true, movesFolders: true),
            destinationIsSourceFolder: false,
            destinationInsideSource: "Projects/Sorted",
            now: Fixture.now
        )

        #expect(moving(result) == ["Other", "loose.png"])
        let projects = try #require(result.skipped.first { $0.candidate.relativePath == "Projects" })
        #expect(projects.reason == .alreadyInPlace)
    }

    @Test("The files inside a folder that cannot move are planned on their own")
    func filesInsideTheHoldingFolder() {
        let sweep = RuleSet(custom: [KindRules.desktopArchive()], builtIn: [])
        let result = planner.makePlan(
            candidates: [folder("Projects"), png("Projects/a.png")],
            rules: sweep,
            options: TidyOptions(includesSubfolders: true, movesFolders: true),
            destinationIsSourceFolder: false,
            destinationInsideSource: "Projects/Sorted",
            now: Fixture.now
        )

        #expect(moving(result) == ["Projects/a.png"])
    }

    @Test("Which folders would land inside themselves, wherever the destination is")
    func filesIntoItself() {
        let projects = folder("Projects")

        // The destination is the folder being tidied.
        #expect(TidyPlanner.filesIntoItself(projects, directory: "Projects/2027", destinationIsSourceFolder: true, destinationInsideSource: nil))
        #expect(!TidyPlanner.filesIntoItself(projects, directory: "Archive", destinationIsSourceFolder: true, destinationInsideSource: nil))
        // Nested inside it, or inside the folder itself.
        #expect(TidyPlanner.filesIntoItself(projects, directory: "Folders", destinationIsSourceFolder: false, destinationInsideSource: "Projects/Sorted"))
        #expect(TidyPlanner.filesIntoItself(projects, directory: "", destinationIsSourceFolder: false, destinationInsideSource: "Projects"))
        #expect(!TidyPlanner.filesIntoItself(projects, directory: "Folders", destinationIsSourceFolder: false, destinationInsideSource: "Sorted"))
        // A name that only begins the same is another folder.
        #expect(!TidyPlanner.filesIntoItself(projects, directory: "", destinationIsSourceFolder: false, destinationInsideSource: "Projects 2"))
        // Elsewhere altogether, nothing lands inside anything here.
        #expect(!TidyPlanner.filesIntoItself(projects, directory: "Projects", destinationIsSourceFolder: false, destinationInsideSource: nil))
        // A file is never a folder to land in.
        #expect(!TidyPlanner.filesIntoItself(png("Projects"), directory: "Projects", destinationIsSourceFolder: true, destinationInsideSource: nil))
    }

    @Test("Without moving folders, files inside a folder are planned on their own, as before")
    func foldersStayPut() {
        let sweep = RuleSet(custom: [KindRules.desktopArchive()], builtIn: [])
        let result = plan(
            [folder("Sub"), png("Sub/a.png")],
            rules: sweep,
            options: TidyOptions(includesSubfolders: true, movesFolders: false)
        )

        #expect(moving(result) == ["Sub/a.png"])
    }

    // MARK: A rule that only renames

    private var renameOnly: RuleSet {
        RuleSet(custom: [TidyRule(
            id: RuleID("stamp"),
            name: "Stamp",
            destinationSubpath: "",
            condition: .nameContains("report"),
            renameStyle: .datePrefix(field: .modified)
        )], builtIn: [])
    }

    @Test("A rule with no folder of its own renames a nested file where it stands")
    func renameOnlyStaysPut() throws {
        let result = plan([Fixture.file("Sub/report.pdf")], rules: renameOnly)

        let entry = try #require(result.movingEntries.first)
        #expect(entry.destinationDirectory == "Sub")
        #expect(entry.resolvedName != "report.pdf")
        #expect(entry.resolvedName.hasSuffix("report.pdf"))
    }

    @Test("The directories a plan inventories agree: the nested file's own folder")
    func renameOnlyInventory() {
        let directories = planner.destinationDirectories(
            candidates: [Fixture.file("Sub/report.pdf"), Fixture.file("report.pdf")],
            rules: renameOnly,
            options: TidyOptions(includesSubfolders: true),
            now: Fixture.now
        )

        #expect(directories == ["", "Sub"])
    }

    @Test("Filing into another folder, a rename-only rule files to the top of it")
    func renameOnlyElsewhere() throws {
        let result = planner.makePlan(
            candidates: [Fixture.file("Sub/report.pdf")],
            rules: renameOnly,
            options: TidyOptions(includesSubfolders: true),
            destinationIsSourceFolder: false,
            now: Fixture.now
        )

        #expect(try #require(result.movingEntries.first).destinationDirectory.isEmpty)
    }
}
