import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// The app behind the window, with the tidy and the undo held open on request
/// and their answers, the gate's answers and History's records scripted.
private final class BusyWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    enum Step: Hashable { case execute, undo, reopen }

    private let lock = NSLock()
    private var gates: [Step: AsyncStream<Void>.Continuation] = [:]
    private var _setAside: [URL] = []
    private var _executed = 0
    private var _opened = 0
    private var _accessAsked = 0
    private var folders: [URL: FolderReference] = [:]

    var holding: Set<Step> = []
    /// Answers to "may a tidy run?", one per ask; the last one repeats.
    var accessAnswers: [TidyAccess] = [.unlocked]
    var executeError: (any Error)?
    /// How many files the tidy says it moved, when not the plan's count.
    var movedCount: Int?
    var undoAnswer: (UUID) -> UndoReceipt = {
        UndoReceipt(recordID: $0, restoredCount: 2, failures: [], state: .fullyUndone)
    }
    var records: [TidyRecord] = []
    /// The plan every read gives, by folder; a re-read can be made to differ.
    var planFor: (URL) -> TidyPlan = { BusyWorkflow.plan(for: $0) }
    var reopenPlanFor: ((URL) -> TidyPlan)?

    var setAsideURLs: [URL] { lock.withLock { _setAside } }
    var executed: Int { lock.withLock { _executed } }
    var opened: Int { lock.withLock { _opened } }
    var accessAsked: Int { lock.withLock { _accessAsked } }

    func isHolding(_ step: Step) -> Bool { lock.withLock { gates[step] != nil } }
    func release(_ step: Step) { lock.withLock { gates.removeValue(forKey: step) }?.finish() }

    private func pass(_ step: Step) async {
        guard holding.contains(step) else { return }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        lock.withLock { gates[step] = continuation }
        for await _ in stream {}
    }

    func folder(for url: URL) -> FolderReference {
        lock.withLock {
            if let known = folders[url] { return known }
            let made = FolderReference(id: FolderID(), url: url)
            folders[url] = made
            return made
        }
    }

    static func plan(for url: URL, files: Int = 2) -> TidyPlan {
        let entries = (0 ..< files).map { index in
            PlanEntry(
                candidate: FileCandidate(relativePath: "\(url.lastPathComponent)-\(index).png"),
                ruleID: RuleID("builtin.images"),
                destinationDirectory: "Images",
                intendedName: "\(url.lastPathComponent)-\(index).png"
            )
        }
        return TidyPlan(groups: [
            PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: entries)
        ])
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        lock.withLock { _opened += 1 }
        return FolderPreview(folder: folder(for: url), plan: planFor(url))
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        let url = lock.withLock { folders.first { $0.value.id == id }?.key }
        return try await openFolder(at: url ?? URL(filePath: "/unknown"), origin: .fileImporter)
    }

    func execute(plan: TidyPlan, folder: FolderReference, filing: PreviewedFiling) async throws -> TidyReceipt {
        lock.withLock { _executed += 1 }
        await pass(.execute)
        if let executeError { throw executeError }
        return TidyReceipt(
            recordID: UUID(),
            movedCount: movedCount ?? plan.movingCount,
            folderCount: plan.destinationFolderCount,
            failures: [],
            duration: 0.1
        )
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        await pass(.undo)
        return undoAnswer(recordID)
    }

    func canSuggestCategories() async -> Bool { false }
    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] { [] }

    func reopenFolder(id: FolderID, acceptingSuggestions accepted: [String: String]) async throws -> FolderPreview {
        await pass(.reopen)
        let url = lock.withLock { folders.first { $0.value.id == id }?.key } ?? URL(filePath: "/unknown")
        return FolderPreview(folder: folder(for: url), plan: (reopenPlanFor ?? planFor)(url))
    }

    func recentFolders() async -> [RecentFolder] { [] }
    func history() async throws -> [TidyRecord] { records }
    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    func historyWasLost() async -> Bool { false }
    func clearHistory() async throws {}
    func showInFinder(folderID: FolderID) async -> Bool { true }
    func neverMove(relativePath: String) async throws {}

    func tidyAccess() async -> TidyAccess {
        lock.withLock {
            _accessAsked += 1
            return accessAnswers.count > 1 ? accessAnswers.removeFirst() : accessAnswers[0]
        }
    }

    func setAside(_ urls: [URL], origin: FolderOrigin) {
        lock.withLock { _setAside += urls }
    }
}

/// Waits until a held step has been reached, without sleeping a fixed time.
@MainActor
private func reach(_ step: BusyWorkflow.Step, in workflow: BusyWorkflow) async {
    while !workflow.isHolding(step) { await Task.yield() }
}

private func failure(_ path: String, _ reason: String) -> MoveFailure {
    MoveFailure(
        operation: FileOperation(
            sourceRelativePath: "Images/\(path)",
            destinationRelativePath: path,
            resolution: .skip
        ),
        reason: reason
    )
}

@MainActor
@Suite("MainViewModel — while files are moving, and what an undo did")
struct MainViewModelBusyTests {
    private let downloads = URL(filePath: "/Users/tester/Downloads")
    private let desktop = URL(filePath: "/Users/tester/Desktop")

    private func previewing(_ workflow: BusyWorkflow = BusyWorkflow()) async -> (MainViewModel, BusyWorkflow) {
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: downloads, origin: .drop)
        return (viewModel, workflow)
    }

    private func receiptFolder(_ viewModel: MainViewModel) -> URL? {
        guard case let .done(folder, _) = viewModel.state else { return nil }
        return folder.url
    }

    // MARK: Nothing replaces a tidy that is moving files

    @Test("A folder dropped during a tidy is let go and named, and the tidy's receipt still lands")
    func dropDuringTidy() async {
        let workflow = BusyWorkflow()
        workflow.holding = [.execute]
        let (viewModel, _) = await previewing(workflow)

        let tidying = Task { await viewModel.tidy() }
        await reach(.execute, in: workflow)
        #expect(viewModel.isBusy)

        await viewModel.open(urls: [desktop], origin: .drop)

        guard case .tidying = viewModel.state else {
            Issue.record("A drop replaced the tidy's screen: \(viewModel.state)")
            return
        }
        #expect(workflow.setAsideURLs == [desktop])
        #expect(viewModel.notice?.contains("Desktop") == true)

        workflow.release(.execute)
        await tidying.value

        #expect(receiptFolder(viewModel) == downloads)
        #expect(workflow.executed == 1)
        // Still said on the receipt: the person dropped a folder and saw
        // nothing happen.
        #expect(viewModel.notice?.contains("Desktop") == true)
        #expect(!viewModel.isBusy)
    }

    @Test("A folder chosen from the list during a tidy is refused, and nothing is read")
    func recentDuringTidy() async {
        let workflow = BusyWorkflow()
        workflow.holding = [.execute]
        let (viewModel, _) = await previewing(workflow)
        let opensBefore = workflow.opened

        let tidying = Task { await viewModel.tidy() }
        await reach(.execute, in: workflow)
        await viewModel.openRecent(
            RecentFolder(id: FolderID(), displayName: "Desktop", path: desktop.path, hasLostAccess: false)
        )
        #expect(workflow.opened == opensBefore)
        #expect(viewModel.notice?.contains("Desktop") == true)

        workflow.release(.execute)
        await tidying.value
        #expect(receiptFolder(viewModel) == downloads)
    }

    @Test("During a tidy there is no going back to the drop target")
    func startOverDuringTidy() async {
        let workflow = BusyWorkflow()
        workflow.holding = [.execute]
        let (viewModel, _) = await previewing(workflow)

        let tidying = Task { await viewModel.tidy() }
        await reach(.execute, in: workflow)
        viewModel.startOver()
        guard case .tidying = viewModel.state else {
            Issue.record("Start Over left a tidy running behind the drop target")
            return
        }

        workflow.release(.execute)
        await tidying.value
        #expect(receiptFolder(viewModel) == downloads)
    }

    @Test("During an undo nothing opens, Tidy Again waits, and the undo's answer lands")
    func busyDuringUndo() async {
        let workflow = BusyWorkflow()
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()
        workflow.holding = [.undo]

        let undoing = Task { await viewModel.undo() }
        await reach(.undo, in: workflow)
        #expect(viewModel.isBusy)

        await viewModel.open(urls: [desktop], origin: .finder)
        await viewModel.tidyAgain()
        viewModel.startOver()
        #expect(workflow.setAsideURLs == [desktop])
        #expect(receiptFolder(viewModel) == downloads)

        workflow.release(.undo)
        await undoing.value
        guard case .undone = viewModel.state else {
            Issue.record("Expected the undo's answer on screen, got \(viewModel.state)")
            return
        }
    }

    @Test("A drop with a file first opens the folder, and lets the file go")
    func foldersFirst() async {
        let (viewModel, workflow) = await previewing()
        let file = URL(filePath: "/Users/tester/report.pdf", directoryHint: .notDirectory)
        let folder = URL(filePath: "/Users/tester/Desktop/", directoryHint: .isDirectory)

        await viewModel.open(urls: [file, folder], origin: .drop)

        guard case let .preview(shown, _, _, _) = viewModel.state else {
            Issue.record("Expected a preview, got \(viewModel.state)")
            return
        }
        #expect(shown.url == folder)
        #expect(workflow.setAsideURLs == [file])
    }

    // MARK: What an undo did, said as it was

    @Test("A partial undo keeps its failures and says how many stayed")
    func partialUndo() async {
        let workflow = BusyWorkflow()
        workflow.undoAnswer = {
            UndoReceipt(
                recordID: $0,
                restoredCount: 9,
                failures: [failure("a.pdf", "It was moved since."), failure("b.pdf", "Use Put Back in the Finder.")],
                state: .partiallyUndone
            )
        }
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()
        await viewModel.undo()

        guard case let .undone(_, receipt) = viewModel.state else {
            Issue.record("Expected the undone state, got \(viewModel.state)")
            return
        }
        #expect(receipt.state == .partiallyUndone)
        #expect(receipt.failures.count == 2)
        #expect(UndoWording.headline(receipt) == "Restored 9 of 11 files")
        #expect(UndoWording.detail(folderName: "Downloads", receipt) == "2 files stayed where they are.")
        #expect(UndoWording.failureLines(receipt) == [
            "a.pdf: It was moved since.",
            "b.pdf: Use Put Back in the Finder."
        ])
    }

    @Test("An undo that put nothing back never says the folder is back to how it was")
    func emptyUndo() async {
        let workflow = BusyWorkflow()
        workflow.undoAnswer = {
            UndoReceipt(recordID: $0, restoredCount: 0, failures: [failure("a.pdf", "Gone.")], state: .notUndone)
        }
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()
        await viewModel.undo()

        guard case let .undone(_, receipt) = viewModel.state else {
            Issue.record("Expected the undone state, got \(viewModel.state)")
            return
        }
        #expect(UndoWording.headline(receipt) == "Nothing could be restored")
        #expect(!UndoWording.detail(folderName: "Downloads", receipt).contains("back to how it was"))
        #expect(UndoWording.detail(folderName: "Downloads", receipt) == "1 file stayed where it is.")
    }

    @Test("A full undo says the folder is back, and lists nothing")
    func fullUndo() async {
        let (viewModel, _) = await previewing()
        await viewModel.tidy()
        await viewModel.undo()

        guard case let .undone(_, receipt) = viewModel.state else {
            Issue.record("Expected the undone state, got \(viewModel.state)")
            return
        }
        #expect(UndoWording.headline(receipt) == "Restored 2 files")
        #expect(UndoWording.detail(folderName: "Downloads", receipt) == "“Downloads” is back to how it was.")
        #expect(UndoWording.failureLines(receipt).isEmpty)
        #expect(UndoWording.unrecordedNote(receipt) == nil)
    }

    @Test("An undo the history could not record says so, and the files are still counted")
    func unrecordedUndo() {
        let receipt = UndoReceipt(
            recordID: UUID(), restoredCount: 3, failures: [], state: .fullyUndone, isRecorded: false
        )
        #expect(UndoWording.unrecordedNote(receipt) != nil)
        #expect(UndoWording.message(receipt).contains("history could not be updated"))
        #expect(UndoWording.headline(receipt) == "Restored 3 files")
    }

    @Test("A long list of failures names the first few and counts the rest")
    func manyFailures() {
        let failures = (0 ..< 8).map { failure("f\($0).pdf", "Gone.") }
        let receipt = UndoReceipt(recordID: UUID(), restoredCount: 1, failures: failures, state: .partiallyUndone)

        let lines = UndoWording.failureLines(receipt, limit: 5)
        #expect(lines.count == 6)
        #expect(lines.last == "and 3 more")
        #expect(UndoWording.failureLines(receipt, limit: 0) == ["and 8 more"])
    }

    // MARK: The receipt and History

    @Test("A tidy undone from History leaves its receipt with no Undo to offer")
    func undoneElsewhere() async {
        let workflow = BusyWorkflow()
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()
        guard case let .done(folder, receipt) = viewModel.state else {
            Issue.record("Expected a receipt")
            return
        }
        #expect(viewModel.canUndoLastTidy)

        var record = TidyRecord(
            id: receipt.recordID,
            performedAt: .now,
            sourceFolderID: folder.id,
            destinationFolderID: folder.id,
            sourceFolderName: "Downloads",
            entries: [TidyRecordEntry(sourceRelativePath: "a.png", destinationRelativePath: "Images/a.png", strategy: .move)],
            createdDirectories: [],
            appVersion: "1.0"
        )
        record.markUndone(by: [FileOperation(sourceRelativePath: "Images/a.png", destinationRelativePath: "a.png", resolution: .skip)])
        workflow.records = [record]

        await viewModel.historyDidChange()

        #expect(!viewModel.canUndoLastTidy)
        #expect(viewModel.lastTidyWasUndoneElsewhere)
        await viewModel.undo()
        #expect(receiptFolder(viewModel) == downloads)
    }

    /// The receipt's tidy as History holds it: two files, `undone` put back
    /// and `left` found gone from where the tidy put them.
    private func record(
        for receipt: TidyReceipt,
        in folder: FolderReference,
        undone: [String] = [],
        left: [String] = []
    ) -> TidyRecord {
        var record = TidyRecord(
            id: receipt.recordID,
            performedAt: .now,
            sourceFolderID: folder.id,
            destinationFolderID: folder.id,
            sourceFolderName: "Downloads",
            entries: ["a.png", "b.png"].map {
                TidyRecordEntry(sourceRelativePath: $0, destinationRelativePath: "Images/\($0)", strategy: .move)
            },
            createdDirectories: [],
            appVersion: "1.0"
        )
        func back(_ name: String) -> FileOperation {
            FileOperation(sourceRelativePath: "Images/\(name)", destinationRelativePath: name, resolution: .skip)
        }
        record.markUndone(by: undone.map(back))
        record.markLeft(by: left.map(back))
        return record
    }

    @Test("A tidy History put back only part of keeps its Undo, which is how the rest are tried again")
    func partlyUndoneElsewhere() async {
        let workflow = BusyWorkflow()
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()
        guard case let .done(folder, receipt) = viewModel.state else {
            Issue.record("Expected a receipt")
            return
        }
        workflow.records = [record(for: receipt, in: folder, undone: ["a.png"])]

        await viewModel.historyDidChange()

        #expect(viewModel.canUndoLastTidy)
        #expect(!viewModel.lastTidyWasUndoneElsewhere)
    }

    @Test("A tidy History left nothing more of to put back offers no Undo, though a file never came back")
    func settledElsewhere() async {
        let workflow = BusyWorkflow()
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()
        guard case let .done(folder, receipt) = viewModel.state else {
            Issue.record("Expected a receipt")
            return
        }
        workflow.records = [record(for: receipt, in: folder, undone: ["a.png"], left: ["b.png"])]

        await viewModel.historyDidChange()

        #expect(!viewModel.canUndoLastTidy)
        #expect(viewModel.lastTidyWasUndoneElsewhere)
    }

    @Test("A tidy History holds with nothing in it is not said to have been undone there")
    func emptyRecordIsNotUndoneElsewhere() async {
        let workflow = BusyWorkflow()
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()
        guard case let .done(folder, receipt) = viewModel.state else {
            Issue.record("Expected a receipt")
            return
        }
        workflow.records = [TidyRecord(
            id: receipt.recordID,
            performedAt: .now,
            sourceFolderID: folder.id,
            destinationFolderID: folder.id,
            sourceFolderName: "Downloads",
            entries: [],
            appVersion: "1.0"
        )]

        await viewModel.historyDidChange()

        #expect(!viewModel.lastTidyWasUndoneElsewhere)
    }

    @Test("A receipt for a tidy that moved nothing offers no Undo, in any layout")
    func nothingMovedNoUndo() async {
        let workflow = BusyWorkflow()
        workflow.movedCount = 0
        let (viewModel, _) = await previewing(workflow)

        await viewModel.tidy()

        #expect(receiptFolder(viewModel) == downloads)
        #expect(!viewModel.canUndoLastTidy)
    }

    @Test("A tidy History still holds as not undone keeps its Undo")
    func notUndoneElsewhere() async {
        let (viewModel, _) = await previewing()
        await viewModel.tidy()
        await viewModel.historyDidChange()
        #expect(viewModel.canUndoLastTidy)
        #expect(!viewModel.lastTidyWasUndoneElsewhere)
    }

    // MARK: Readings worked out once per change

    @Test("The plan's digest follows every change to the plan, read once or many times")
    func digestFollowsThePlan() async throws {
        let (viewModel, _) = await previewing()
        let first = try #require(viewModel.planDigest)
        let entry = try #require(first.plan.movingEntries.first)
        #expect(viewModel.planDigest?.plan == first.plan)

        viewModel.setSelected(false, entryID: entry.id)

        let after = try #require(viewModel.planDigest)
        #expect(after.plan.movingCount == first.plan.movingCount - 1)
        #expect(viewModel.planDigest?.plan == after.plan)

        viewModel.setSelected(true, entryID: entry.id)
        #expect(viewModel.planDigest?.plan.movingCount == first.plan.movingCount)
    }

    @Test("Where the tidy put the files follows the receipt, and is empty without one")
    func tidiedFoldersFollowTheReceipt() async {
        let (viewModel, _) = await previewing()
        #expect(viewModel.tidiedFolders.isEmpty)

        await viewModel.tidy()
        let folders = viewModel.tidiedFolders
        #expect(!folders.isEmpty)
        #expect(viewModel.tidiedFolders == folders)

        viewModel.startOver()
        #expect(viewModel.tidiedFolders.isEmpty)
    }

    // MARK: The unlock

    @Test("Free tidies given back since the button was drawn are found before the unlock is shown")
    func gateAskedAgain() async {
        let workflow = BusyWorkflow()
        workflow.accessAnswers = [.exhausted, .free(remaining: 1)]
        let (viewModel, _) = await previewing(workflow)
        #expect(viewModel.access == .exhausted)

        await viewModel.tidy()

        #expect(!viewModel.isShowingUnlock)
        #expect(workflow.executed == 1)
        #expect(receiptFolder(viewModel) == downloads)
    }

    @Test("Still no free tidies: the unlock is shown and nothing moves")
    func gateStillSaysNo() async {
        let workflow = BusyWorkflow()
        workflow.accessAnswers = [.exhausted]
        let (viewModel, _) = await previewing(workflow)

        await viewModel.tidy()

        #expect(viewModel.isShowingUnlock)
        #expect(workflow.executed == 0)
        guard case .preview = viewModel.state else {
            Issue.record("Expected the plan to stay on screen")
            return
        }
    }

    @Test("A tidy the last gate refuses comes back with every untick and settled clash kept")
    func unlockBounceKeepsChoices() async throws {
        let workflow = BusyWorkflow()
        workflow.executeError = TidyAccessError.unlockRequired
        workflow.planFor = { url in
            TidyPlan(groups: [
                PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: [
                    PlanEntry(
                        candidate: FileCandidate(relativePath: "a.png"),
                        ruleID: RuleID("builtin.images"),
                        destinationDirectory: "Images",
                        intendedName: "a.png"
                    ),
                    PlanEntry(
                        candidate: FileCandidate(relativePath: "b.png"),
                        ruleID: RuleID("builtin.images"),
                        destinationDirectory: "Images",
                        intendedName: "b.png",
                        numberedName: "b 2.png",
                        conflict: .existingFile
                    ),
                    PlanEntry(
                        candidate: FileCandidate(relativePath: "c.png"),
                        ruleID: RuleID("builtin.images"),
                        destinationDirectory: "Images",
                        intendedName: "c.png"
                    )
                ])
            ])
        }
        let (viewModel, _) = await previewing(workflow)
        viewModel.setSelected(false, entryID: "a.png")
        viewModel.setResolution(.skip, entryID: "b.png")

        await viewModel.tidy()
        #expect(viewModel.isShowingUnlock)

        // A re-plan rebuilds every entry ticked and on its default; the
        // choices have to be put back on it.
        await viewModel.planInputsChanged()
        let plan = try #require(viewModel.plan)
        #expect(plan.allEntries.first { $0.id == "a.png" }?.isSelected == false)
        #expect(plan.allEntries.first { $0.id == "b.png" }?.resolution == .skip)
    }

    // MARK: Leaving a plan

    /// A plan of three files, the second of which clashes with one already
    /// filed, so every kind of choice can be made on it.
    private func choosing() -> BusyWorkflow {
        let workflow = BusyWorkflow()
        workflow.planFor = { _ in
            TidyPlan(groups: [
                PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: [
                    PlanEntry(
                        candidate: FileCandidate(relativePath: "a.png"),
                        ruleID: RuleID("builtin.images"),
                        destinationDirectory: "Images",
                        intendedName: "a.png"
                    ),
                    PlanEntry(
                        candidate: FileCandidate(relativePath: "b.png"),
                        ruleID: RuleID("builtin.images"),
                        destinationDirectory: "Images",
                        intendedName: "b.png",
                        numberedName: "b 2.png",
                        conflict: .existingFile
                    )
                ])
            ])
        }
        return workflow
    }

    private func isAtDrop(_ viewModel: MainViewModel) -> Bool {
        if case .drop = viewModel.state { true } else { false }
    }

    @Test("Cancel on a plan nobody has touched goes straight back, asking nothing")
    func cancelUntouchedPlan() async {
        let (viewModel, _) = await previewing(choosing())
        #expect(!viewModel.hasChoices)

        viewModel.cancelPlan()

        #expect(isAtDrop(viewModel))
        #expect(!viewModel.isConfirmingCancel)
    }

    @Test("Cancel on a plan with a file unticked asks first, and keeping it keeps the untick")
    func cancelAsksAndKeeps() async throws {
        let (viewModel, _) = await previewing(choosing())
        viewModel.setSelected(false, entryID: "a.png")

        viewModel.cancelPlan()

        #expect(viewModel.isConfirmingCancel)
        #expect(viewModel.plan != nil)

        viewModel.keepPlan()

        #expect(!viewModel.isConfirmingCancel)
        let plan = try #require(viewModel.plan)
        #expect(plan.allEntries.first { $0.id == "a.png" }?.isSelected == false)
    }

    @Test("Discarding goes back to the start, and the next plan starts with no choices")
    func cancelAsksAndDiscards() async {
        let (viewModel, _) = await previewing(choosing())
        viewModel.setSelected(false, entryID: "a.png")
        viewModel.cancelPlan()

        viewModel.discardPlan()

        #expect(isAtDrop(viewModel))
        #expect(!viewModel.isConfirmingCancel)
        await viewModel.open(url: downloads, origin: .drop)
        #expect(!viewModel.hasChoices)
    }

    @Test("A clash settled is a choice too, and so is a suggestion taken up")
    func everyKindOfChoice() async throws {
        let (settled, _) = await previewing(choosing())
        settled.setResolution(.skip, entryID: "b.png")
        #expect(settled.hasChoices)

        let (accepting, _) = await previewing(choosing())
        let suggestion = try #require(CategorySuggestion(relativePath: "a.png", category: .receipt))
        await accepting.accept(suggestion)
        #expect(accepting.hasChoices)
    }

    @Test("A file ticked back leaves nothing to lose, so Cancel no longer asks")
    func untickUndone() async {
        let (viewModel, _) = await previewing(choosing())
        viewModel.setSelected(false, entryID: "a.png")
        viewModel.setSelected(true, entryID: "a.png")

        viewModel.cancelPlan()

        #expect(isAtDrop(viewModel))
    }

    @Test("Another folder opened while the question is up takes it away, and is not what Discard throws away")
    func questionGoesWithItsPlan() async {
        let (viewModel, _) = await previewing(choosing())
        viewModel.setSelected(false, entryID: "a.png")
        viewModel.cancelPlan()
        #expect(viewModel.isConfirmingCancel)

        await viewModel.open(url: desktop, origin: .drop)

        #expect(!viewModel.isConfirmingCancel)
        viewModel.discardPlan()
        #expect(viewModel.plan != nil)
    }

    @Test("Away from a plan, Cancel's question is never asked")
    func cancelAwayFromAPlan() async {
        let (viewModel, _) = await previewing(choosing())
        viewModel.setSelected(false, entryID: "a.png")
        await viewModel.tidy()
        #expect(receiptFolder(viewModel) == downloads)

        viewModel.cancelPlan()
        viewModel.discardPlan()

        #expect(!viewModel.isConfirmingCancel)
        #expect(receiptFolder(viewModel) == downloads)
    }

    // MARK: Choices follow where a file is headed

    @Test("A clash settled for one destination is not applied when a re-plan sends the file elsewhere")
    func clashChoiceFollowsDestination() async throws {
        let workflow = BusyWorkflow()
        func plan(directory: String) -> TidyPlan {
            TidyPlan(groups: [
                PlanGroup(ruleID: RuleID("r"), title: directory, entries: [
                    PlanEntry(
                        candidate: FileCandidate(relativePath: "a.png"),
                        ruleID: RuleID("r"),
                        destinationDirectory: directory,
                        intendedName: "a.png",
                        numberedName: "a 2.png",
                        conflict: .existingFile
                    )
                ])
            ])
        }
        workflow.planFor = { _ in plan(directory: "Images") }
        let (viewModel, _) = await previewing(workflow)
        viewModel.setResolution(.replace, entryID: "a.png")
        #expect(viewModel.plan?.allEntries.first?.resolution == .replace)

        // The same destination again: the choice stands.
        await viewModel.planInputsChanged()
        #expect(viewModel.plan?.allEntries.first?.resolution == .replace)

        // Somewhere else, where another file clashes: it must not be replaced.
        workflow.reopenPlanFor = { _ in plan(directory: "Photos") }
        await viewModel.planInputsChanged()
        let entry = try #require(viewModel.plan?.allEntries.first)
        #expect(entry.destinationDirectory == "Photos")
        #expect(entry.resolution == .keepBoth)
    }

    @Test("A re-plan still out when the same folder is opened again does not land on it")
    func replanAcrossReopen() async {
        let workflow = BusyWorkflow()
        workflow.holding = [.reopen]
        workflow.reopenPlanFor = { BusyWorkflow.plan(for: $0, files: 7) }
        let (viewModel, _) = await previewing(workflow)

        let replan = Task { await viewModel.planInputsChanged() }
        await reach(.reopen, in: workflow)
        await viewModel.open(url: downloads, origin: .drop)
        workflow.release(.reopen)
        await replan.value

        #expect(viewModel.plan?.candidateCount == 2)
    }
}
