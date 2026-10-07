import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// The app behind the window, scripted per test. Any step can be held open
/// until the test lets it finish, so the user can be made to move on while
/// it is under way.
private final class EdgeWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    enum Failure: Error { case scripted }
    enum Step: Hashable { case open, execute, reopen, planInputs, neverMove }

    private let lock = NSLock()
    private var gates: [Step: AsyncStream<Void>.Continuation] = [:]
    private var _opened: [URL] = []
    private var _executed = 0
    private var _undone = 0
    private var _shownInFinder: [FolderID] = []
    private var _setAside: [URL] = []
    private var _reopened = 0

    var holding: Set<Step> = []
    var openError: (any Error)?
    var reopenError: (any Error)?
    var neverMoveError: (any Error)?
    var access: TidyAccess = .unlocked
    var filingDestination: FolderReference?
    var offeredSuggestions: [CategorySuggestion] = []
    /// What every preview says it was made from, and what the settings say now.
    var previewInputs: PlanInputs?
    var currentInputs: PlanInputs?

    var opened: [URL] { lock.withLock { _opened } }
    var executed: Int { lock.withLock { _executed } }
    var undone: Int { lock.withLock { _undone } }
    var shownInFinder: [FolderID] { lock.withLock { _shownInFinder } }
    var setAsideURLs: [URL] { lock.withLock { _setAside } }
    var reopened: Int { lock.withLock { _reopened } }

    func isHolding(_ step: Step) -> Bool { lock.withLock { gates[step] != nil } }
    func release(_ step: Step) { lock.withLock { gates.removeValue(forKey: step) }?.finish() }

    /// Waits here while the step is held. Ends early if the task is cancelled,
    /// and carries on regardless, as a step that ignores cancellation would.
    private func pass(_ step: Step) async {
        guard holding.contains(step) else { return }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        lock.withLock { gates[step] = continuation }
        for await _ in stream {}
    }

    /// One folder per URL, so two opens of one path are one folder.
    private var folders: [URL: FolderReference] = [:]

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

    private func preview(of url: URL) -> FolderPreview {
        FolderPreview(
            folder: folder(for: url),
            plan: Self.plan(for: url),
            filing: PreviewedFiling(destination: filingDestination, options: .standard),
            inputs: previewInputs
        )
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        lock.withLock { _opened.append(url) }
        await pass(.open)
        if let openError { throw openError }
        return preview(of: url)
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        let url = lock.withLock { folders.first { $0.value.id == id }?.key }
        return try await openFolder(at: url ?? URL(filePath: "/unknown"), origin: .fileImporter)
    }

    func planInputs(forFolder id: FolderID) async -> PlanInputs? {
        await pass(.planInputs)
        return currentInputs
    }

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        lock.withLock { _executed += 1 }
        await pass(.execute)
        return TidyReceipt(
            recordID: UUID(),
            movedCount: plan.movingCount,
            folderCount: plan.destinationFolderCount,
            failures: [],
            duration: 0.1
        )
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        lock.withLock { _undone += 1 }
        return UndoReceipt(recordID: recordID, restoredCount: 2, failures: [], state: .fullyUndone)
    }

    func canSuggestCategories() async -> Bool { !offeredSuggestions.isEmpty }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        offeredSuggestions
    }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        lock.withLock { _reopened += 1 }
        await pass(.reopen)
        if let reopenError { throw reopenError }
        let url = lock.withLock { folders.first { $0.value.id == id }?.key }
        return preview(of: url ?? URL(filePath: "/unknown"))
    }

    func recentFolders() async -> [RecentFolder] { [] }
    func history() async throws -> [TidyRecord] { [] }
    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    func historyWasLost() async -> Bool { false }
    func clearHistory() async throws {}

    func showInFinder(folderID: FolderID) async -> Bool {
        lock.withLock { _shownInFinder.append(folderID) }
        return true
    }

    func neverMove(relativePath: String) async throws {
        await pass(.neverMove)
        if let neverMoveError { throw neverMoveError }
    }

    func tidyAccess() async -> TidyAccess { access }

    func setAside(_ urls: [URL], origin: FolderOrigin) {
        lock.withLock { _setAside += urls }
    }
}

@MainActor
@Suite("MainViewModel — asked to do something at the wrong moment")
struct MainViewModelEdgeTests {
    private let downloads = URL(filePath: "/Users/tester/Downloads")
    private let desktop = URL(filePath: "/Users/tester/Desktop")

    private func previewing(
        _ workflow: EdgeWorkflow = EdgeWorkflow()
    ) async -> (MainViewModel, EdgeWorkflow) {
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: downloads, origin: .drop)
        return (viewModel, workflow)
    }

    private func shownFolder(_ viewModel: MainViewModel) -> URL? {
        guard case let .preview(folder, _, _, _) = viewModel.state else { return nil }
        return folder.url
    }

    // MARK: Nothing on screen to act on

    @Test("With nothing open, every action that needs a plan does nothing")
    func actionsWithNothingOpen() async {
        let workflow = EdgeWorkflow()
        let viewModel = MainViewModel(workflow: workflow)

        await viewModel.tidy()
        await viewModel.undo()
        await viewModel.tidyAgain()
        await viewModel.neverMove(FileCandidate(relativePath: "a.png"))
        await viewModel.planInputsChanged()
        await viewModel.createRule(from: ["a.png"])
        viewModel.setSelected(false, entryID: "a.png")

        guard case .drop = viewModel.state else {
            Issue.record("Expected the drop target, got \(viewModel.state)")
            return
        }
        #expect(workflow.executed == 0)
        #expect(workflow.undone == 0)
        #expect(workflow.opened.isEmpty)
        #expect(workflow.reopened == 0)
        #expect(await viewModel.revealTidiedFolder() == false)
        #expect(workflow.shownInFinder.isEmpty)
    }

    @Test("With nothing open, the window reads as ready for a folder")
    func derivedValuesWithNothingOpen() {
        let viewModel = MainViewModel(workflow: EdgeWorkflow())

        #expect(viewModel.plan == nil)
        #expect(viewModel.planDigest == nil)
        #expect(viewModel.summary == nil)
        #expect(viewModel.primaryActionTitle == "Tidy")
        #expect(!viewModel.canTidy)
        #expect(viewModel.ruleSourceSummary == nil)
        #expect(viewModel.ruleSourcesDestination == nil)
        #expect(viewModel.previewedFolderID == nil)
        #expect(viewModel.tidiedFolders.isEmpty)
        #expect(!viewModel.canUndoLastTidy)
    }

    @Test("An empty drop opens nothing and lets nothing go")
    func emptyDrop() async {
        let workflow = EdgeWorkflow()
        let viewModel = MainViewModel(workflow: workflow)

        await viewModel.open(urls: [], origin: .drop)

        guard case .drop = viewModel.state else {
            Issue.record("Expected the drop target, got \(viewModel.state)")
            return
        }
        #expect(workflow.opened.isEmpty)
        #expect(workflow.setAsideURLs.isEmpty)
    }

    // MARK: While a folder is being read

    @Test("Tidy pressed while the folder is still being read moves nothing")
    func tidyWhileScanning() async {
        let workflow = EdgeWorkflow()
        workflow.holding = [.open]
        let viewModel = MainViewModel(workflow: workflow)

        let opening = Task { await viewModel.open(url: downloads, origin: .drop) }
        while !workflow.isHolding(.open) { await Task.yield() }
        guard case let .scanning(name) = viewModel.state else {
            Issue.record("Expected the scan, got \(viewModel.state)")
            return
        }
        #expect(name == "Downloads")

        await viewModel.tidy()
        await viewModel.undo()
        #expect(workflow.executed == 0)
        #expect(workflow.undone == 0)

        workflow.release(.open)
        await opening.value
        #expect(shownFolder(viewModel) == downloads)
    }

    // MARK: Opening what is not a folder

    /// The workflow is what finds out; the window's part is to say so in the
    /// system's words rather than a type name, and to leave the way back open.
    @Test("A file dropped instead of a folder ends on an explanation, not a preview")
    func fileInsteadOfAFolder() async {
        let workflow = EdgeWorkflow()
        workflow.openError = CocoaError(.fileReadInvalidFileName)
        let viewModel = MainViewModel(workflow: workflow)

        await viewModel.open(urls: [URL(filePath: "/Users/tester/Downloads/report.pdf")], origin: .drop)

        guard case let .failure(message) = viewModel.state else {
            Issue.record("Expected a failure, got \(viewModel.state)")
            return
        }
        #expect(!message.isEmpty)
        #expect(!message.contains("CocoaError"))
        #expect(viewModel.notice == nil)

        viewModel.startOver()
        guard case .drop = viewModel.state else {
            Issue.record("Expected the drop target after starting over")
            return
        }
    }

    @Test("Several folders dropped whose first cannot be read still let the rest go, and claim nothing")
    func severalDroppedFirstFails() async {
        let workflow = EdgeWorkflow()
        workflow.openError = EdgeWorkflow.Failure.scripted
        let viewModel = MainViewModel(workflow: workflow)
        let photos = URL(filePath: "/Users/tester/Photos")

        await viewModel.open(urls: [downloads, desktop, photos], origin: .drop)

        #expect(workflow.opened == [downloads])
        // The scope each of the others arrived with is given back either way.
        #expect(workflow.setAsideURLs == [desktop, photos])
        guard case .failure = viewModel.state else {
            Issue.record("Expected a failure, got \(viewModel.state)")
            return
        }
        // "opened only Downloads" would be untrue: nothing opened.
        #expect(viewModel.notice == nil)
    }

    @Test("Several folders dropped over a preview replace it, and the notice names the new one")
    func severalDroppedOverAPreview() async {
        let (viewModel, workflow) = await previewing()

        await viewModel.open(urls: [desktop, downloads], origin: .drop)

        #expect(shownFolder(viewModel) == desktop)
        #expect(workflow.setAsideURLs == [downloads])
        #expect(viewModel.notice?.contains("Desktop") == true)
        #expect(viewModel.notice?.contains("Downloads") == false)
    }

    // MARK: Around the receipt

    @Test("A second undo after the first has finished does nothing")
    func undoTwice() async {
        let (viewModel, workflow) = await previewing()
        await viewModel.tidy()

        await viewModel.undo()
        await viewModel.undo()

        #expect(workflow.undone == 1)
        guard case let .undone(_, receipt) = viewModel.state else {
            Issue.record("Expected the undone state, got \(viewModel.state)")
            return
        }
        #expect(receipt.restoredCount == 2)
    }

    @Test("A second tidy from the receipt does nothing: the plan it ran is spent")
    func tidyFromTheReceipt() async {
        let (viewModel, workflow) = await previewing()
        await viewModel.tidy()

        await viewModel.tidy()

        #expect(workflow.executed == 1)
        guard case .done = viewModel.state else {
            Issue.record("Expected the receipt, got \(viewModel.state)")
            return
        }
    }

    @Test("Show in Finder opens the folder the files were filed into, after an undo too")
    func revealFollowsTheFiling() async {
        let workflow = EdgeWorkflow()
        let sorted = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Sorted"))
        workflow.filingDestination = sorted
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()

        #expect(await viewModel.revealTidiedFolder())
        await viewModel.undo()
        #expect(await viewModel.revealTidiedFolder())

        #expect(workflow.shownInFinder == [sorted.id, sorted.id])
    }

    @Test("Show in Finder with a preview on screen opens nothing")
    func revealFromThePreview() async {
        let (viewModel, workflow) = await previewing()

        #expect(await viewModel.revealTidiedFolder() == false)
        #expect(workflow.shownInFinder.isEmpty)
    }

    @Test("Tidy Again from the receipt reads the same folder again")
    func tidyAgainFromTheReceipt() async {
        let (viewModel, workflow) = await previewing()
        await viewModel.tidy()

        await viewModel.tidyAgain()

        #expect(shownFolder(viewModel) == downloads)
        #expect(workflow.opened == [downloads, downloads])
        #expect(viewModel.tidiedFolders.isEmpty)
    }

    // MARK: The unlock

    @Test("Closing the unlock sheet puts it away and runs nothing")
    func dismissingTheUnlock() async {
        let workflow = EdgeWorkflow()
        workflow.access = .exhausted
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()
        #expect(viewModel.isShowingUnlock)

        viewModel.dismissUnlock()

        #expect(!viewModel.isShowingUnlock)
        #expect(workflow.executed == 0)
        #expect(viewModel.plan != nil)
    }

    @Test("An unlock settled with no plan on screen tidies nothing, and says it may")
    func settlingWithNoPlan() async {
        let workflow = EdgeWorkflow()
        let viewModel = MainViewModel(workflow: workflow)

        #expect(await viewModel.settleUnlock())
        #expect(workflow.executed == 0)
        #expect(viewModel.access == .unlocked)
    }

    @Test("A store change that still says no leaves the sheet up and moves nothing")
    func storeChangeStillExhausted() async {
        let workflow = EdgeWorkflow()
        workflow.access = .exhausted
        let (viewModel, _) = await previewing(workflow)
        await viewModel.tidy()

        await viewModel.storeDidChange()

        #expect(viewModel.isShowingUnlock)
        #expect(workflow.executed == 0)
        #expect(viewModel.primaryActionTitle == "Unlock to Tidy")
    }

    @Test("The last free tidy is offered as an ordinary tidy, not as the unlock")
    func lastFreeTidy() async {
        let workflow = EdgeWorkflow()
        workflow.access = .free(remaining: 1)
        let (viewModel, _) = await previewing(workflow)

        #expect(viewModel.primaryActionTitle == "Tidy 2 Files")
        await viewModel.tidy()

        #expect(!viewModel.isShowingUnlock)
        #expect(workflow.executed == 1)
    }

    // MARK: The plan's digest

    @Test("The digest reads the plan on screen with its remarks, and goes with it")
    func digestFollowsThePlan() async throws {
        let workflow = EdgeWorkflow()
        let remark = try #require(CategorySuggestion(relativePath: "Downloads-0.png", category: .receipt))
        workflow.offeredSuggestions = [remark]
        let (viewModel, _) = await previewing(workflow)
        while viewModel.isReadingFiles { await Task.yield() }

        let digest = try #require(viewModel.planDigest)
        #expect(digest.movingCount == 2)
        #expect(digest.folderCount == 1)
        #expect(digest.suggestion(for: try #require(viewModel.plan?.allEntries.first)) == remark)

        await viewModel.tidy()
        #expect(viewModel.planDigest == nil)
    }

    // MARK: Never Move This

    @Test("A file left alone whose folder cannot be read again says so, keeping the plan")
    func neverMoveThenRereadFails() async throws {
        let (viewModel, workflow) = await previewing()
        workflow.reopenError = EdgeWorkflow.Failure.scripted
        let candidate = try #require(viewModel.plan?.allEntries.first?.candidate)

        await viewModel.neverMove(candidate)

        #expect(viewModel.notice == "That file will be left alone. Re-open the folder to see the change.")
        #expect(shownFolder(viewModel) == downloads)
    }
}

@MainActor
@Suite("MainViewModel — answers that land after the user has moved on")
struct MainViewModelLateAnswerTests {
    private let downloads = URL(filePath: "/Users/tester/Downloads")
    private let desktop = URL(filePath: "/Users/tester/Desktop")

    private func previewing(_ workflow: EdgeWorkflow) async -> MainViewModel {
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: downloads, origin: .drop)
        return viewModel
    }

    private func shownFolder(_ viewModel: MainViewModel) -> URL? {
        guard case let .preview(folder, _, _, _) = viewModel.state else { return nil }
        return folder.url
    }

    private func isOnTheDropTarget(_ viewModel: MainViewModel) -> Bool {
        if case .drop = viewModel.state { return true }
        return false
    }

    private static func inputs(includingSubfolders: Bool) -> PlanInputs {
        var options = TidyOptions.standard
        options.includesSubfolders = includingSubfolders
        return PlanInputs(rules: RuleSet(), exclusions: .standard, destination: nil, options: options)
    }

    @Test("A read that finishes after the user went back is dropped, even one that ignored being stopped")
    func lateReadIsDropped() async {
        let workflow = EdgeWorkflow()
        workflow.holding = [.open]
        let viewModel = MainViewModel(workflow: workflow)

        let opening = Task { await viewModel.open(url: downloads, origin: .drop) }
        while !workflow.isHolding(.open) { await Task.yield() }
        viewModel.startOver()
        workflow.release(.open)
        await opening.value

        #expect(isOnTheDropTarget(viewModel))
    }

    @Test("A settings change checked only after the user left reads nothing again")
    func lateInputCheck() async {
        let workflow = EdgeWorkflow()
        workflow.previewInputs = Self.inputs(includingSubfolders: false)
        workflow.currentInputs = Self.inputs(includingSubfolders: true)
        let viewModel = await previewing(workflow)
        workflow.holding = [.planInputs]

        let change = Task { await viewModel.planInputsChanged() }
        while !workflow.isHolding(.planInputs) { await Task.yield() }
        viewModel.startOver()
        workflow.release(.planInputs)
        await change.value

        #expect(workflow.reopened == 0)
        #expect(isOnTheDropTarget(viewModel))
    }

    @Test("A settings change's re-plan that lands after the user left changes nothing")
    func lateReplan() async {
        let workflow = EdgeWorkflow()
        let viewModel = await previewing(workflow)
        workflow.holding = [.reopen]

        let change = Task { await viewModel.planInputsChanged() }
        while !workflow.isHolding(.reopen) { await Task.yield() }
        viewModel.startOver()
        workflow.release(.reopen)
        await change.value

        #expect(isOnTheDropTarget(viewModel))
    }

    @Test("A settings change's re-plan that fails after the user left says nothing")
    func lateReplanFailure() async {
        let workflow = EdgeWorkflow()
        let viewModel = await previewing(workflow)
        workflow.holding = [.reopen]
        workflow.reopenError = EdgeWorkflow.Failure.scripted

        let change = Task { await viewModel.planInputsChanged() }
        while !workflow.isHolding(.reopen) { await Task.yield() }
        await viewModel.open(url: desktop, origin: .drop)
        workflow.release(.reopen)
        await change.value

        #expect(shownFolder(viewModel) == desktop)
        #expect(viewModel.notice == nil)
    }

    /// Forgetting the folder closes its plan — but only while that plan is the
    /// one on screen. Another folder opened meanwhile has not been forgotten.
    @Test("A folder found forgotten after another was opened leaves the other open")
    func lateForgottenFolder() async {
        let workflow = EdgeWorkflow()
        let viewModel = await previewing(workflow)
        workflow.holding = [.reopen]
        workflow.reopenError = FolderAccessError.notGranted(workflow.folder(for: downloads).id)

        let change = Task { await viewModel.planInputsChanged() }
        while !workflow.isHolding(.reopen) { await Task.yield() }
        await viewModel.open(url: desktop, origin: .drop)
        workflow.release(.reopen)
        await change.value

        #expect(shownFolder(viewModel) == desktop)
    }

    @Test("A file left alone whose re-read lands after another folder opened leaves that folder's plan")
    func lateNeverMoveReplan() async throws {
        let workflow = EdgeWorkflow()
        let viewModel = await previewing(workflow)
        let candidate = try #require(viewModel.plan?.allEntries.first?.candidate)
        workflow.holding = [.reopen]

        let leaving = Task { await viewModel.neverMove(candidate) }
        while !workflow.isHolding(.reopen) { await Task.yield() }
        await viewModel.open(url: desktop, origin: .drop)
        workflow.release(.reopen)
        await leaving.value

        #expect(shownFolder(viewModel) == desktop)
        #expect(viewModel.plan?.allEntries.map(\.id) == ["Desktop-0.png", "Desktop-1.png"])
    }

    @Test("A file left alone whose re-read fails after another folder opened says nothing there")
    func lateNeverMoveReplanFailure() async throws {
        let workflow = EdgeWorkflow()
        let viewModel = await previewing(workflow)
        let candidate = try #require(viewModel.plan?.allEntries.first?.candidate)
        workflow.holding = [.reopen]
        workflow.reopenError = EdgeWorkflow.Failure.scripted

        let leaving = Task { await viewModel.neverMove(candidate) }
        while !workflow.isHolding(.reopen) { await Task.yield() }
        await viewModel.open(url: desktop, origin: .drop)
        workflow.release(.reopen)
        await leaving.value

        #expect(shownFolder(viewModel) == desktop)
        #expect(viewModel.notice == nil)
    }

    @Test("An ignore list that refuses a file after another folder opened says nothing there")
    func lateNeverMoveRefusal() async throws {
        let workflow = EdgeWorkflow()
        let viewModel = await previewing(workflow)
        let candidate = try #require(viewModel.plan?.allEntries.first?.candidate)
        workflow.holding = [.neverMove]
        workflow.neverMoveError = EdgeWorkflow.Failure.scripted

        let leaving = Task { await viewModel.neverMove(candidate) }
        while !workflow.isHolding(.neverMove) { await Task.yield() }
        await viewModel.open(url: desktop, origin: .drop)
        workflow.release(.neverMove)
        await leaving.value

        #expect(shownFolder(viewModel) == desktop)
        #expect(viewModel.notice == nil)
    }
}

@MainActor
@Suite("MainViewModel — picks and ticks that name nothing in the plan")
struct MainViewModelUnknownIDTests {
    private let downloads = URL(filePath: "/Users/tester/Downloads")

    @Test("Unticking a group the plan does not have changes nothing, then or after a re-plan")
    func unknownGroup() async {
        let workflow = EdgeWorkflow()
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: downloads, origin: .drop)

        viewModel.setSelected(false, groupID: RuleID("builtin.nothing"))
        #expect(viewModel.plan?.movingCount == 2)

        await viewModel.planInputsChanged()
        #expect(viewModel.plan?.movingCount == 2)
    }

    @Test("Create Rule on files no longer in the plan opens no editor")
    func createRuleOnVanishedFiles() async {
        let workflow = EdgeWorkflow()
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: downloads, origin: .drop)
        var factoryCalls = 0
        viewModel.ruleEditorFactory = { seed, _, onSaved in
            factoryCalls += 1
            return RuleEditorViewModel(seed: seed, store: RecordingSettingsStore(), folderID: nil, folderName: nil, onSaved: onSaved)
        }

        await viewModel.createRule(from: ["gone.png"])
        await viewModel.createRule(from: [])

        #expect(factoryCalls == 0)
        #expect(viewModel.ruleEditor == nil)
    }

    @Test("A row's Create Rule means the picked files it is among, or the row alone")
    func createRuleMenuTargets() async {
        let viewModel = MainViewModel(workflow: EdgeWorkflow())
        await viewModel.open(url: downloads, origin: .drop)
        viewModel.pick("Downloads-0.png", .alone)
        viewModel.pick("Downloads-1.png", .toggle)

        #expect(CreateRuleMenuItem(viewModel: viewModel, path: "Downloads-0.png").targets == ["Downloads-0.png", "Downloads-1.png"])
        #expect(CreateRuleMenuItem(viewModel: viewModel, path: "other.png").targets == ["other.png"])
    }

    /// The Workbench shows the plan a part at a time, and lets the picks go
    /// as the part changes: picks made where they cannot be seen were taken
    /// into a rule made from what can.
    @Test("Letting the picks go lets the ⇧-click's starting point go too")
    func clearPicks() async {
        let viewModel = MainViewModel(workflow: EdgeWorkflow())
        await viewModel.open(url: downloads, origin: .drop)
        let shown = ["Downloads-0.png", "Downloads-1.png", "Downloads-2.png"]
        viewModel.pick("Downloads-0.png", .alone)
        viewModel.pick("Downloads-1.png", .toggle)

        viewModel.clearPicks()

        #expect(viewModel.pickedForRule.isEmpty)
        // With nowhere to run from, a ⇧-click picks the one file.
        viewModel.pick("Downloads-2.png", .extend(over: shown))
        #expect(viewModel.pickedForRule == ["Downloads-2.png"])
    }

    @Test("A row's Create Rule built before a pick says the pick when it is shown")
    func createRuleMenuFollowsLaterPicks() async {
        let viewModel = MainViewModel(workflow: EdgeWorkflow())
        await viewModel.open(url: downloads, origin: .drop)
        let item = CreateRuleMenuItem(viewModel: viewModel, path: "Downloads-0.png")
        #expect(item.targets == ["Downloads-0.png"])

        viewModel.pick("Downloads-0.png", .alone)
        viewModel.pick("Downloads-1.png", .toggle)

        #expect(item.targets == ["Downloads-0.png", "Downloads-1.png"])
    }

    @Test("A remark taken up with no plan on screen asks for no re-plan")
    func acceptWithNoPlan() async throws {
        let workflow = EdgeWorkflow()
        let viewModel = MainViewModel(workflow: workflow)
        let remark = try #require(CategorySuggestion(relativePath: "a.pdf", category: .receipt))

        await viewModel.accept(remark)

        #expect(workflow.reopened == 0)
        #expect(viewModel.acceptedSuggestions.isEmpty)
    }
}

/// Only what the protocol requires, so the defaults it supplies are the ones
/// in play: no plan inputs to compare, and nothing done with folders set aside.
private final class BareWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _reopens = 0
    let folder = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Downloads"))

    var reopens: Int { lock.withLock { _reopens } }

    /// The preview says what it was made from; the workflow cannot say what
    /// the settings are now, so the two never compare equal.
    private var preview: FolderPreview {
        FolderPreview(
            folder: folder,
            plan: EdgeWorkflow.plan(for: folder.url),
            inputs: PlanInputs(rules: RuleSet(), exclusions: .standard, destination: nil, options: .standard)
        )
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview { preview }
    func openRecentFolder(id: FolderID) async throws -> FolderPreview { preview }
    func execute(plan: TidyPlan, folder: FolderReference, filing: PreviewedFiling) async throws -> TidyReceipt {
        TidyReceipt(recordID: UUID(), movedCount: 0, folderCount: 0, failures: [], duration: 0)
    }
    func undo(recordID: UUID) async throws -> UndoReceipt {
        UndoReceipt(recordID: recordID, restoredCount: 0, failures: [], state: .fullyUndone)
    }
    func canSuggestCategories() async -> Bool { false }
    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] { [] }
    func reopenFolder(id: FolderID, acceptingSuggestions accepted: [String: String]) async throws -> FolderPreview {
        lock.withLock { _reopens += 1 }
        return preview
    }
    func recentFolders() async -> [RecentFolder] { [] }
    func history() async throws -> [TidyRecord] { [] }
    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    func historyWasLost() async -> Bool { false }
    func clearHistory() async throws {}
    func showInFinder(folderID: FolderID) async -> Bool { true }
    func neverMove(relativePath: String) async throws {}
    func tidyAccess() async -> TidyAccess { .unlocked }
}

@MainActor
@Suite("MainViewModel — a workflow that leaves the optional parts out")
struct MainViewModelBareWorkflowTests {
    @Test("With no way to tell what a plan was made from, every settings change reads the folder again")
    func everyChangeRereads() async {
        let workflow = BareWorkflow()
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: workflow.folder.url, origin: .drop)

        await viewModel.planInputsChanged()
        await viewModel.planInputsChanged()

        #expect(workflow.reopens == 2)
        #expect(viewModel.plan != nil)
    }

    @Test("Several folders dropped still open the first and say so, with nothing to set the rest aside")
    func severalDroppedWithNoSetAside() async {
        let workflow = BareWorkflow()
        let viewModel = MainViewModel(workflow: workflow)

        await viewModel.open(urls: [workflow.folder.url, URL(filePath: "/Users/tester/Desktop")], origin: .drop)

        #expect(viewModel.plan != nil)
        #expect(viewModel.notice?.contains("Downloads") == true)
    }
}

@MainActor
@Suite("HistoryViewModel — a row that is no longer listed")
struct HistoryGoneRowTests {
    @Test("Show in Finder on a tidy no longer in the list opens nothing and says nothing")
    func unknownRow() async {
        let workflow = EdgeWorkflow()
        let viewModel = HistoryViewModel(workflow: workflow)
        await viewModel.load()

        await viewModel.showInFinder(id: UUID())

        #expect(workflow.shownInFinder.isEmpty)
        #expect(viewModel.message == nil)
    }
}
