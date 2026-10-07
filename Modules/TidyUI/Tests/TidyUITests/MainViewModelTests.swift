import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Scriptable stand-in for the whole app behind the UI.
private final class WorkflowStub: TidyWorkflowProviding, @unchecked Sendable {
    enum Failure: Error, Equatable {
        case scripted
    }

    private let lock = NSLock()
    var plan: TidyPlan
    var openError: (any Error)?
    var executeError: (any Error)?
    var undoError: (any Error)?
    var recents: [RecentFolder] = []
    private(set) var executedPlans: [TidyPlan] = []
    private(set) var undoneRecords: [UUID] = []

    /// The folder every open hands back. Changed to open another.
    var folder = FolderReference(
        id: FolderID(),
        url: URL(fileURLWithPath: "/Users/tester/Downloads")
    )

    init(plan: TidyPlan = TidyPlan()) {
        self.plan = plan
    }

    private(set) var openOrigins: [FolderOrigin] = []

    /// The folder's own rules that are switched on.
    /// How much of the list the folder uses, as the preview says it.
    var ruleUse: RuleUse = .everyRule
    /// Set when the tidy files into a folder other than the one being read.
    var destinationFolderName: String?
    /// What every preview is made from, and what the settings say now.
    var inputs: PlanInputs?

    func planInputs(forFolder id: FolderID) async -> PlanInputs? { inputs }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        lock.withLock { openOrigins.append(origin) }
        if let openError { throw openError }
        return FolderPreview(
            folder: folder,
            plan: plan,
            ruleUse: ruleUse,
            inputs: inputs,
            destinationFolderName: destinationFolderName
        )
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        try await openFolder(at: folder.url, origin: .fileImporter)
    }

    var offeredSuggestions: [CategorySuggestion] = []
    var reopenError: (any Error)?
    /// The plan handed back once suggestions have been accepted.
    var replannedPlan: TidyPlan?
    private(set) var acceptedByReopen: [[String: String]] = []

    func canSuggestCategories() async -> Bool { true }

    func suggestions(
        for plan: TidyPlan,
        folder: FolderReference
    ) async -> [CategorySuggestion] {
        offeredSuggestions
    }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        lock.withLock { acceptedByReopen.append(accepted) }
        if let reopenError { throw reopenError }
        return FolderPreview(
            folder: folder,
            plan: replannedPlan ?? plan,
            ruleUse: ruleUse,
            inputs: inputs,
            destinationFolderName: destinationFolderName
        )
    }

    /// False when the tidy is to report that its journal write failed.
    var recordsTidies = true

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        if let executeError { throw executeError }
        lock.withLock { executedPlans.append(plan) }
        return TidyReceipt(
            recordID: UUID(),
            movedCount: plan.movingCount,
            folderCount: plan.destinationFolderCount,
            failures: [],
            duration: 0.8,
            isRecorded: recordsTidies
        )
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        if let undoError { throw undoError }
        lock.withLock { undoneRecords.append(recordID) }
        return UndoReceipt(
            recordID: recordID,
            restoredCount: 3,
            failures: [],
            state: .fullyUndone
        )
    }

    func recentFolders() async -> [RecentFolder] { recents }
    func history() async throws -> [TidyRecord] { [] }
    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    var lostHistory = false
    func historyWasLost() async -> Bool { lostHistory }
    func clearHistory() async throws {}

    private(set) var neverMoved: [String] = []
    var neverMoveError: (any Error)?

    private(set) var shownInFinder: [FolderID] = []

    func showInFinder(folderID: FolderID) async -> Bool {
        shownInFinder.append(folderID)
        return true
    }

    func neverMove(relativePath: String) async throws {
        if let neverMoveError { throw neverMoveError }
        neverMoved.append(relativePath)
    }

    /// What the gate answers, and what it may answer next: a tidy uses a free
    /// one up, and a purchase unlocks.
    var access: TidyAccess = .unlocked
    private(set) var accessQueries = 0

    func tidyAccess() async -> TidyAccess {
        accessQueries += 1
        return access
    }

    private(set) var setAsideURLs: [URL] = []
    private(set) var setAsideOrigins: [FolderOrigin] = []

    func setAside(_ urls: [URL], origin: FolderOrigin) {
        setAsideURLs += urls
        setAsideOrigins.append(origin)
    }
}

private enum Sample {
    static func plan(imageCount: Int = 2, unsorted: Int = 1) -> TidyPlan {
        let entries = (0 ..< imageCount).map { index in
            PlanEntry(
                candidate: FileCandidate(relativePath: "photo\(index).png"),
                ruleID: RuleID("builtin.images"),
                destinationDirectory: "Images",
                intendedName: "photo\(index).png"
            )
        }
        return TidyPlan(
            groups: [
                PlanGroup(
                    ruleID: RuleID("builtin.images"),
                    title: "Images",
                    entries: entries
                )
            ],
            unsorted: (0 ..< unsorted).map { FileCandidate(relativePath: "mystery\($0).xyz") }
        )
    }
}

@MainActor
@Suite("MainViewModel")
struct MainViewModelTests {
    private func makeViewModel(
        _ workflow: WorkflowStub = WorkflowStub()
    ) -> (MainViewModel, WorkflowStub) {
        (MainViewModel(workflow: workflow), workflow)
    }

    // MARK: Cautions

    @Test("A project folder's caution reaches the preview")
    func cautionIsCarriedToThePreview() async {
        let plan = TidyPlan(cautions: [.holdsAProject(name: "Sortbot.xcodeproj")])
        let stub = WorkflowStub(plan: plan)
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.plan?.cautions == [.holdsAProject(name: "Sortbot.xcodeproj")])
        // A caution, never a refusal: the folder is still previewed and still
        // tidyable, which is the whole difference from a protected location.
        guard case .preview = viewModel.state else {
            Issue.record("Expected a preview, not a refusal")
            return
        }
    }

    @Test("An ordinary folder carries no caution")
    func ordinaryFolderHasNoCaution() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.plan?.cautions.isEmpty == true)
    }

    // MARK: Never moving a file

    @Test("Never moving a file records the exclusion and re-plans without it")
    func neverMoveExcludesAndReplans() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        let candidate = viewModel.plan?.movingEntries.first?.candidate

        await viewModel.neverMove(candidate!)

        #expect(stub.neverMoved == [candidate!.relativePath])
        // Re-planned rather than struck from the list: a plan edited in place
        // starts to disagree with the one the engine would produce.
        #expect(!stub.acceptedByReopen.isEmpty)
        #expect(viewModel.notice == nil)
    }

    @Test("A file that could not be excluded says so and leaves the plan alone")
    func neverMoveFailureIsReported() async {
        let stub = WorkflowStub(plan: Sample.plan())
        stub.neverMoveError = WorkflowStub.Failure.scripted
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        let candidate = viewModel.plan?.movingEntries.first?.candidate

        await viewModel.neverMove(candidate!)

        #expect(viewModel.notice != nil)
        // Still previewing: one file failing to be excluded must not take the
        // whole plan off the screen.
        guard case .preview = viewModel.state else {
            Issue.record("Expected the preview to survive")
            return
        }
    }

    @Test("A notice can be dismissed, and does not follow the user to another folder")
    func noticeIsCleared() async {
        let stub = WorkflowStub(plan: Sample.plan())
        stub.neverMoveError = WorkflowStub.Failure.scripted
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.neverMove(viewModel.plan!.movingEntries.first!.candidate)
        #expect(viewModel.notice != nil)

        viewModel.dismissNotice()
        #expect(viewModel.notice == nil)

        stub.neverMoveError = nil
        await viewModel.neverMove(viewModel.plan!.movingEntries.first!.candidate)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        #expect(viewModel.notice == nil)
    }

    @Test("The preview says when files are being filed out to another folder")
    func destinationElsewhereIsNamed() async {
        let stub = WorkflowStub(plan: Sample.plan())
        stub.destinationFolderName = "Archive"
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.destinationFolderName == "Archive")
    }

    @Test("Filing in place says nothing extra, and leaving the folder clears it")
    func inPlaceNamesNoDestination() async {
        let stub = WorkflowStub(plan: Sample.plan())
        stub.destinationFolderName = "Archive"
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        stub.destinationFolderName = nil
        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.destinationFolderName == nil)
    }

    // MARK: Opening a folder

    @Test("The window starts in the drop state")
    func startsInDropState() {
        let (viewModel, _) = makeViewModel()

        guard case .drop = viewModel.state else {
            Issue.record("Expected the drop state")
            return
        }
        #expect(viewModel.plan == nil)
    }

    @Test("Opening a folder produces a preview, and moves nothing")
    func openProducesPreview() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)

        guard case let .preview(_, plan, _, _) = viewModel.state else {
            Issue.record("Expected a preview")
            return
        }
        #expect(plan.movingCount == 2)
        #expect(stub.executedPlans.isEmpty)
    }

    @Test("A refused folder is explained in plain language, not an error code")
    func refusedFolderMessage() async {
        let stub = WorkflowStub()
        stub.openError = TidyError.folderRefused(.homeRoot)
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: URL(fileURLWithPath: "/Users/tester"), origin: .drop)

        guard case let .failure(message) = viewModel.state else {
            Issue.record("Expected a failure state")
            return
        }
        #expect(message.contains("home folder"))
        #expect(message.contains("Downloads"))
    }

    @Test("A recent folder opens straight into a preview")
    func openRecent() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let recent = RecentFolder(
            id: stub.folder.id,
            displayName: "Downloads",
            path: "/Users/tester/Downloads",
            hasLostAccess: false
        )
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.openRecent(recent)

        #expect(viewModel.plan?.movingCount == 2)
    }

    @Test("Recent folders are refreshed after opening a folder")
    func refreshesRecents() async {
        let stub = WorkflowStub(plan: Sample.plan())
        stub.recents = [
            RecentFolder(
                id: FolderID(),
                displayName: "Downloads",
                path: "/Users/tester/Downloads",
                hasLostAccess: false
            )
        ]
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.recentFolders.map(\.displayName) == ["Downloads"])
    }

    @Test("The sidebar lists recent folders by name, not by when they were used")
    func recentsByName() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let recent = { (name: String, path: String) in
            RecentFolder(id: FolderID(), displayName: name, path: path, hasLostAccess: false)
        }
        // Most recently used first, as the workflow hands them over.
        stub.recents = [
            recent("Zdjęcia", "/Users/tester/Zdjęcia"),
            recent("Scans 10", "/Users/tester/Scans 10"),
            recent("Downloads", "/Volumes/Backup/Downloads"),
            recent("desktop", "/Users/tester/desktop"),
            recent("Scans 2", "/Users/tester/Scans 2"),
            recent("Downloads", "/Users/tester/Downloads")
        ]
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.refreshRecentFolders()

        #expect(viewModel.recentFoldersByName.map(\.path) == [
            "/Users/tester/desktop",
            "/Users/tester/Downloads",
            "/Volumes/Backup/Downloads",
            "/Users/tester/Scans 2",
            "/Users/tester/Scans 10",
            "/Users/tester/Zdjęcia"
        ])
        #expect(viewModel.recentFolders.first?.displayName == "Zdjęcia")
    }

    // MARK: Summary and primary action

    @Test("The primary action names exactly how many files will move")
    func primaryActionTitle() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.primaryActionTitle == "Sort 2 Files")
        #expect(viewModel.canTidy)
    }

    @Test("The action label stays grammatical for a single file")
    func singularActionTitle() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 1))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.primaryActionTitle == "Sort 1 File")
    }

    @Test("The summary counts the whole scan, including files that stay put")
    func summaryIncludesUnsorted() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2, unsorted: 1))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.summary == "2 of 3 files will move into 1 folder")
    }

    @Test("An empty folder says so rather than offering a pointless action")
    func emptyFolderSummary() async {
        let stub = WorkflowStub(plan: TidyPlan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.summary == "This folder has nothing to sort.")
        #expect(!viewModel.canTidy)
    }

    @Test("Deselecting everything disables the action instead of moving nothing")
    func deselectingEverything() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        viewModel.setSelected(false, groupID: RuleID("builtin.images"))

        #expect(!viewModel.canTidy)
        #expect(viewModel.summary == "Nothing selected to move.")
    }

    // MARK: Editing the plan

    @Test("Deselecting one entry updates the count and the button")
    func deselectEntry() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        viewModel.setSelected(false, entryID: "photo0.png")

        #expect(viewModel.plan?.movingCount == 1)
        #expect(viewModel.primaryActionTitle == "Sort 1 File")
    }

    @Test("Several folders dropped at once open the first, say so, and let the rest go")
    func severalFoldersDropped() async throws {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        let others = [
            URL(filePath: "/Users/tester/Desktop"),
            URL(filePath: "/Users/tester/Documents")
        ]

        await viewModel.open(urls: [stub.folder.url] + others, origin: .drop)

        #expect(viewModel.plan != nil)
        #expect(stub.setAsideURLs == others)
        #expect(stub.setAsideOrigins == [.drop])
        let notice = try #require(viewModel.notice)
        #expect(notice.contains(stub.folder.url.lastPathComponent))
    }

    @Test("One folder dropped says nothing about the others")
    func oneFolderDropped() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(urls: [stub.folder.url], origin: .drop)

        #expect(viewModel.notice == nil)
        #expect(stub.setAsideURLs.isEmpty)
    }

    @Test("Changing a conflict resolution is kept in the plan that runs, name and all")
    func changeResolution() async throws {
        let clash = PlanEntry(
            candidate: FileCandidate(relativePath: "photo0.png"),
            ruleID: RuleID("builtin.images"),
            destinationDirectory: "Images",
            intendedName: "photo0.png",
            numberedName: "photo0 2.png",
            conflict: .existingFile
        )
        let stub = WorkflowStub(
            plan: TidyPlan(groups: [
                PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: [clash])
            ])
        )
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        viewModel.setResolution(.replace, entryID: "photo0.png")
        await viewModel.tidy()

        let operation = try #require(stub.executedPlans.first?.operations().first)
        #expect(operation.resolution == .replace)
        #expect(operation.destinationRelativePath == "Images/photo0.png")
    }

    @Test("Editing the plan outside the preview state is ignored")
    func editingIgnoredOutsidePreview() {
        let (viewModel, _) = makeViewModel()

        viewModel.setSelected(false, entryID: "photo0.png")

        guard case .drop = viewModel.state else {
            Issue.record("Expected to stay in the drop state")
            return
        }
    }

    // MARK: Tidying

    @Test("Tidying executes exactly the previewed plan and shows a receipt")
    func tidyProducesReceipt() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        await viewModel.tidy()

        guard case let .done(_, receipt) = viewModel.state else {
            Issue.record("Expected the done state")
            return
        }
        #expect(receipt.movedCount == 2)
        #expect(stub.executedPlans.count == 1)
    }

    @Test("Only the selected entries are handed to the workflow")
    func tidyHonoursSelection() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        viewModel.setSelected(false, entryID: "photo0.png")

        await viewModel.tidy()

        let executed = stub.executedPlans.first?.operations().map(\.sourceRelativePath)
        #expect(executed == ["photo1.png"])
    }

    @Test("Tidying with nothing selected does nothing at all")
    func tidyWithNothingSelected() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 1))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        viewModel.setSelected(false, entryID: "photo0.png")

        await viewModel.tidy()

        #expect(stub.executedPlans.isEmpty)
        #expect(viewModel.plan != nil)
    }

    @Test("A failure during the tidy is surfaced, not swallowed")
    func tidyFailure() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 1))
        stub.executeError = WorkflowStub.Failure.scripted
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        await viewModel.tidy()

        guard case .failure = viewModel.state else {
            Issue.record("Expected a failure state")
            return
        }
    }

    // MARK: Undo

    @Test("Undo restores the tidy and reports how many files came back")
    func undo() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        await viewModel.undo()

        guard case let .undone(_, receipt) = viewModel.state else {
            Issue.record("Expected the undone state")
            return
        }
        #expect(receipt.restoredCount == 3)
        #expect(stub.undoneRecords.count == 1)
    }

    @Test("A second Undo while the first is running is ignored")
    func secondUndoIsIgnored() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        async let first: Void = viewModel.undo()
        async let second: Void = viewModel.undo()
        _ = await (first, second)

        #expect(stub.undoneRecords.count == 1)
        guard case let .undone(_, receipt) = viewModel.state else {
            Issue.record("Expected the undone state")
            return
        }
        #expect(receipt.restoredCount == 3)
        #expect(!viewModel.isUndoing)
    }

    @Test("The receipt remembers where the tidy put the files")
    func receiptListsWhereFilesWent() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 3))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        #expect(viewModel.tidiedFolders.map(\.directory) == ["Images"])
        #expect(viewModel.tidiedFolders.map(\.count) == [3])
    }

    @Test("Show in Finder on the receipt opens the folder that was tidied")
    func revealOpensTheTidiedFolder() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        #expect(await viewModel.revealTidiedFolder() == false)

        await viewModel.tidy()

        #expect(await viewModel.revealTidiedFolder())
        #expect(stub.shownInFinder == [stub.folder.id])
    }

    @Test("Tidy Again previews the same folder afresh")
    func tidyAgainReopensTheFolder() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()
        await viewModel.undo()

        await viewModel.tidyAgain()

        guard case let .preview(folder, _, _, _) = viewModel.state else {
            Issue.record("Expected a fresh preview")
            return
        }
        #expect(folder.id == stub.folder.id)
    }

    // MARK: The unlock

    @Test("With the free tidies used up, Tidy offers the unlock and moves nothing")
    func exhaustedOffersTheUnlock() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.access = .exhausted
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.primaryActionTitle == "Unlock to Sort")
        await viewModel.tidy()

        #expect(viewModel.isShowingUnlock)
        #expect(stub.executedPlans.isEmpty)
        #expect(viewModel.plan != nil)
    }

    @Test("A free tidy runs, and the count is asked for again afterwards")
    func freeTidyRuns() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.access = .free(remaining: 1)
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        let queriesBefore = stub.accessQueries

        await viewModel.tidy()

        #expect(stub.executedPlans.count == 1)
        #expect(!viewModel.isShowingUnlock)
        #expect(stub.accessQueries > queriesBefore)
    }

    @Test("A tidy the last gate refuses goes back to the plan, with the unlock on offer")
    func lastGateRefusal() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.executeError = TidyAccessError.unlockRequired
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        await viewModel.tidy()

        #expect(viewModel.plan != nil)
        #expect(viewModel.isShowingUnlock)
        #expect(viewModel.access == .exhausted)
    }

    @Test("Once unlocked, the sheet goes and the tidy that asked for it runs")
    func unlockCompletesTheTidy() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.access = .exhausted
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        stub.access = .unlocked
        let settled = await viewModel.settleUnlock()

        #expect(settled)
        #expect(!viewModel.isShowingUnlock)
        #expect(stub.executedPlans.count == 1)
    }

    @Test("A purchase approved later, with the sheet still up, runs the tidy that asked")
    func approvalArrivesWithTheSheetUp() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.access = .exhausted
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        stub.access = .unlocked
        await viewModel.storeDidChange()

        #expect(!viewModel.isShowingUnlock)
        #expect(stub.executedPlans.count == 1)
    }

    /// A refund, or a purchase made in Settings: the button has to say what
    /// pressing it will do before it is pressed.
    @Test("A change at the store with no sheet up only asks again")
    func storeChangeRefreshesAccess() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        #expect(viewModel.primaryActionTitle != "Unlock to Sort")

        stub.access = .exhausted
        await viewModel.storeDidChange()

        #expect(viewModel.primaryActionTitle == "Unlock to Sort")
        #expect(!viewModel.isShowingUnlock)
        #expect(stub.executedPlans.isEmpty)
    }

    @Test("A restore that found nothing leaves the sheet up")
    func nothingRestored() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.access = .exhausted
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        let settled = await viewModel.settleUnlock()

        #expect(!settled)
        #expect(viewModel.isShowingUnlock)
        #expect(stub.executedPlans.isEmpty)
    }

    @Test("Undo is only possible straight after a tidy")
    func undoRequiresReceipt() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        await viewModel.undo()

        #expect(stub.undoneRecords.isEmpty)
    }

    @Test("A tidy that could not be written down does not offer an undo it cannot perform")
    func anUnrecordedTidyOffersNoUndo() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.recordsTidies = false
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        #expect(!viewModel.canUndoLastTidy)

        // Pressed anyway — through the keyboard shortcut, or a stale view — it
        // must do nothing rather than reach a journal with no record in it and
        // replace the receipt with an error.
        await viewModel.undo()

        #expect(stub.undoneRecords.isEmpty)
        guard case .done = viewModel.state else {
            Issue.record("Expected the receipt to stay on screen")
            return
        }
    }

    @Test("A tidy that was written down does offer an undo")
    func aRecordedTidyOffersUndo() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        #expect(viewModel.canUndoLastTidy)
    }

    @Test("Nothing outside the receipt offers an undo")
    func undoIsOnlyOfferedOnTheReceipt() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 1))
        let (viewModel, _) = makeViewModel(stub)
        #expect(!viewModel.canUndoLastTidy)

        await viewModel.open(url: stub.folder.url, origin: .drop)
        #expect(!viewModel.canUndoLastTidy)
    }

    @Test("A failed undo is reported rather than pretending it worked")
    func undoFailure() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 1))
        stub.undoError = WorkflowStub.Failure.scripted
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.tidy()

        await viewModel.undo()

        guard case .failure = viewModel.state else {
            Issue.record("Expected a failure state")
            return
        }
    }

    // MARK: Navigation

    @Test("Starting over returns to the drop state")
    func startOver() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        viewModel.startOver()

        guard case .drop = viewModel.state else {
            Issue.record("Expected the drop state")
            return
        }
    }

    @Test("Where the folder came from is passed through, so scopes stay balanced")
    func passesOrigin() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)
        await viewModel.open(url: stub.folder.url, origin: .fileImporter)

        #expect(stub.openOrigins == [.drop, .fileImporter])
    }

    /// The line is how the rules are reached from the plan, so it is always
    /// there — and it leads to the folder's settings when the folder differs.
    @Test("The rule sources are named, and lead to where those rules are chosen")
    func ruleSourceSummary() async {
        let stub = WorkflowStub(plan: Sample.plan())
        stub.ruleUse = RuleUse(applied: 18, listed: 18)
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)
        #expect(viewModel.ruleSourceSummary == "Using: every rule")
        #expect(viewModel.ruleSourcesDestination == .rules)

        stub.ruleUse = RuleUse(applied: 16, listed: 18)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.ruleSourceSummary == "Rules used for Downloads: 16 of 18")
        #expect(viewModel.ruleSourcesDestination == .folder(stub.folder.id))
    }

    @Test("A swept folder says so, and leads to the switch in its settings")
    func sweptFolderIsNamed() async {
        let stub = WorkflowStub(plan: Sample.plan())
        stub.ruleUse = RuleUse(applied: 18, listed: 18, sweeps: true)
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.ruleSourceSummary == "Using: the archive sweep for Downloads")
        #expect(viewModel.ruleSourcesDestination == .folder(stub.folder.id))
    }

    @Test("A folder that uses none of the rules says none, rather than every rule")
    func folderUsingNoRules() async {
        let stub = WorkflowStub(plan: Sample.plan())
        stub.ruleUse = RuleUse(applied: 0, listed: 5)
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.ruleSourceSummary == "Rules used for Downloads: 0 of 5")
    }

    @Test("Files are picked the Finder's way: alone, ⌘ to add or remove, ⇧ for a run")
    func pickingFiles() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 3, unsorted: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        viewModel.pick("photo0.png", .alone)
        viewModel.pick("photo2.png", .toggle)
        #expect(viewModel.pickedForRule == ["photo0.png", "photo2.png"])

        viewModel.pick("photo2.png", .toggle)
        #expect(viewModel.pickedForRule == ["photo0.png"])

        // A run goes from the last file clicked — photo2, just ⌘-clicked
        // off — to this one, and adds to what is picked.
        let shown = ["photo0.png", "photo1.png", "photo2.png", "mystery0.xyz", "mystery1.xyz"]
        viewModel.pick("mystery1.xyz", .extend(over: shown))
        #expect(viewModel.pickedForRule == ["photo0.png", "photo2.png", "mystery0.xyz", "mystery1.xyz"])

        #expect(viewModel.ruleTargets(clicked: "photo2.png") == viewModel.pickedForRule)
        #expect(viewModel.ruleTargets(clicked: "photo1.png") == ["photo1.png"])
    }

    @Test("Picks do not survive opening another folder")
    func picksAreForgottenOnOpen() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        viewModel.pick("photo0.png", .alone)

        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(viewModel.pickedForRule.isEmpty)
    }

    @Test("Creating a rule seeds the editor from the picked files, and says whether a rule has them")
    func createRuleSeedsTheEditor() async throws {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 1, unsorted: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        var seeds: [RuleSeed] = []
        var created: (@MainActor () async -> Void)?
        viewModel.ruleEditorFactory = { seed, folder, onCreated in
            seeds.append(seed)
            created = onCreated
            return RuleEditorViewModel(
                seed: seed, store: RecordingSettingsStore(), folderID: folder.id, folderName: folder.displayName
            )
        }

        await viewModel.createRule(from: ["mystery0.xyz", "mystery1.xyz"])
        #expect(seeds.last?.checksFirst == false)
        #expect(seeds.last?.drafts.first?.kind == .nameBeginsWith)
        #expect(viewModel.ruleEditor != nil)

        viewModel.pick("photo0.png", .alone)
        await viewModel.createRule(from: ["photo0.png"])
        #expect(seeds.last?.checksFirst == true)

        await created?()
        #expect(viewModel.pickedForRule.isEmpty)
    }

    /// What the last editor made is to call once it has saved.
    @MainActor
    private final class EditorsMade {
        var saved: (@MainActor () async -> Void)?
    }

    /// Makes editors that save nowhere, keeping the last one's "saved" for a
    /// test to call when it likes.
    private func makeEditors(
        for viewModel: MainViewModel,
        whileMaking: @escaping @MainActor () async -> Void = {}
    ) -> EditorsMade {
        let made = EditorsMade()
        viewModel.ruleEditorFactory = { seed, folder, onCreated in
            made.saved = onCreated
            await whileMaking()
            return RuleEditorViewModel(
                seed: seed, store: RecordingSettingsStore(), folderID: folder.id, folderName: folder.displayName
            )
        }
        return made
    }

    private static let desktop = FolderReference(id: FolderID(), url: URL(fileURLWithPath: "/Users/tester/Desktop"))

    @Test("Opening another folder closes the rule being made from the last one's files")
    func openingAnotherFolderClosesTheEditor() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        _ = makeEditors(for: viewModel)
        await viewModel.createRule(from: ["photo0.png"])
        #expect(viewModel.ruleEditor != nil)

        stub.folder = Self.desktop
        await viewModel.open(url: Self.desktop.url, origin: .finder)

        #expect(viewModel.ruleEditor == nil)
    }

    @Test("A rule saved for the last folder leaves what is picked in this one alone")
    func lateSaveKeepsTheNewFoldersPicks() async throws {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        let made = makeEditors(for: viewModel)
        await viewModel.createRule(from: ["photo0.png"])

        stub.folder = Self.desktop
        await viewModel.open(url: Self.desktop.url, origin: .finder)
        viewModel.pick("photo1.png", .alone)
        let saved = try #require(made.saved)
        await saved()

        #expect(viewModel.pickedForRule == ["photo1.png"])
    }

    @Test("An editor that is ready only after another folder opened is not shown over it")
    func editorMadeTooLateIsDropped() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        _ = makeEditors(for: viewModel) {
            stub.folder = Self.desktop
            await viewModel.open(url: Self.desktop.url, origin: .finder)
        }

        await viewModel.createRule(from: ["photo0.png"])

        #expect(viewModel.ruleEditor == nil)
        #expect(viewModel.previewedFolderID == Self.desktop.id)
    }

    @Test("A rule made from files a rule already takes is to be checked first")
    func seedFromPlacedFilesChecksFirst() async throws {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 3, unsorted: 1))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        var seeds: [RuleSeed] = []
        viewModel.ruleEditorFactory = { seed, folder, _ in
            seeds.append(seed)
            return RuleEditorViewModel(
                seed: seed, store: RecordingSettingsStore(), folderID: folder.id, folderName: folder.displayName
            )
        }

        await viewModel.createRule(from: ["mystery0.xyz"])
        #expect(seeds.last?.checksFirst == false)

        await viewModel.createRule(from: ["photo0.png", "mystery0.xyz"])
        #expect(seeds.last?.checksFirst == true)
    }

    @Test("Without a way to make rules, the plan offers none")
    func noFactoryNoRule() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        #expect(!viewModel.canCreateRules)
        await viewModel.createRule(from: ["photo0.png"])
        #expect(viewModel.ruleEditor == nil)
    }

    @Test("A settings change re-plans the folder on screen, keeping the user's ticks")
    func settingsChangeReplans() async throws {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        viewModel.setSelected(false, entryID: "photo0.png")

        stub.replannedPlan = Sample.plan(imageCount: 3)
        await viewModel.planInputsChanged()

        let plan = try #require(viewModel.plan)
        #expect(plan.allEntries.count == 3)
        #expect(plan.allEntries.first { $0.id == "photo0.png" }?.isSelected == false)
    }

    private static func inputs(ignoring paths: Set<String> = []) -> PlanInputs {
        var exclusions = ExclusionPolicy.standard
        exclusions.ignoredRelativePaths = paths
        return PlanInputs(
            rules: RuleSet(custom: [], builtIn: []),
            exclusions: exclusions,
            destination: nil,
            options: .standard
        )
    }

    @Test("A settings change that leaves this plan's inputs as they were reads nothing again")
    func unrelatedChangeDoesNotReplan() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.inputs = Self.inputs()
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        stub.replannedPlan = Sample.plan(imageCount: 3)
        await viewModel.planInputsChanged()

        #expect(stub.acceptedByReopen.isEmpty)
        #expect(viewModel.plan?.allEntries.count == 2)
    }

    @Test("A settings change to what this plan was made from plans it again")
    func relatedChangeReplans() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.inputs = Self.inputs()
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        stub.inputs = Self.inputs(ignoring: ["photo0.png"])
        stub.replannedPlan = Sample.plan(imageCount: 3)
        await viewModel.planInputsChanged()

        #expect(stub.acceptedByReopen.count == 1)
        #expect(viewModel.plan?.allEntries.count == 3)
    }

    @Test("A settings change with no preview on screen plans nothing")
    func settingsChangeWithoutPreview() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)

        await viewModel.planInputsChanged()

        #expect(stub.acceptedByReopen.isEmpty)
        #expect(viewModel.plan == nil)
    }

    @Test("A re-plan that cannot read the folder keeps the plan and says why")
    func settingsChangeReplanFails() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        stub.reopenError = CocoaError(.fileReadNoPermission)

        await viewModel.planInputsChanged()

        #expect(viewModel.plan != nil)
        #expect(viewModel.notice != nil)
    }

    @Test("Forgetting the folder on screen closes its plan, so there is no tidy left to offer")
    func forgettingThePreviewedFolder() async {
        let stub = WorkflowStub(plan: Sample.plan())
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)
        stub.reopenError = FolderAccessError.notGranted(stub.folder.id)

        await viewModel.planInputsChanged()

        guard case .drop = viewModel.state else {
            Issue.record("Expected the drop target, not \(viewModel.state)")
            return
        }
        #expect(!viewModel.canTidy)
    }

    @Test("Editing the plan keeps the folder's rule count")
    func editingPreservesRuleCount() async {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.ruleUse = RuleUse(applied: 3, listed: 7)
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        viewModel.setSelected(false, entryID: "photo0.png")

        #expect(viewModel.ruleSourceSummary == "Rules used for Downloads: 3 of 7")
        #expect(viewModel.plan?.movingCount == 1)
    }

    @Test("A change to how many rules the folder uses re-plans, even with its rules unchanged")
    func ruleUseChangeReplans() async throws {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.inputs = Self.inputs()
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        // A rule given to another folder: this folder's rules are the same,
        // but the count beside its plan is not.
        stub.inputs = PlanInputs(
            rules: RuleSet(custom: [], builtIn: []),
            exclusions: .standard,
            destination: nil,
            options: .standard,
            ruleUse: RuleUse(applied: 0, listed: 1)
        )
        stub.ruleUse = RuleUse(applied: 0, listed: 1)
        await viewModel.planInputsChanged()

        #expect(viewModel.ruleSourceSummary == "Rules used for Downloads: 0 of 1")
    }

    /// A file found moved back, or a longer grace period, changes what the
    /// plan would move — and the plan on screen is where that is noticed.
    @Test("A change to the folder's watch re-plans the preview on screen")
    func watchChangeReplans() async throws {
        let stub = WorkflowStub(plan: Sample.plan(imageCount: 2))
        stub.inputs = Self.inputs()
        let (viewModel, _) = makeViewModel(stub)
        await viewModel.open(url: stub.folder.url, origin: .drop)

        stub.inputs = PlanInputs(
            rules: RuleSet(custom: [], builtIn: []),
            exclusions: .standard,
            destination: nil,
            options: .standard,
            watch: WatchPolicy(isEnabled: true, learnedExceptions: ["photo0.png"])
        )
        stub.replannedPlan = Sample.plan(imageCount: 1)
        await viewModel.planInputsChanged()

        #expect(try #require(viewModel.plan).allEntries.count == 1)
    }

    @Test("Drag targeting is reflected for the drop-zone highlight")
    func dropTargeting() {
        let (viewModel, _) = makeViewModel()

        viewModel.setDropTargeted(true)
        #expect(viewModel.isDropTargeted)

        viewModel.setDropTargeted(false)
        #expect(!viewModel.isDropTargeted)
    }
}
