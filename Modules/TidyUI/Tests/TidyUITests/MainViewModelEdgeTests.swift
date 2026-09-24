import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// The app behind the window, scripted per test, with two gates: a read or a
/// tidy can be held open until the test lets it finish.
private final class EdgeWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    private var openGate: AsyncStream<Void>.Continuation?
    private var executeGate: AsyncStream<Void>.Continuation?
    private var _opened: [URL] = []
    private var _executed = 0
    private var _undone = 0
    private var _shownInFinder: [FolderID] = []
    private var _setAside: [URL] = []
    private var _reopened = 0

    var holdsOpen = false
    var holdsExecute = false
    var openError: (any Error)?
    var reopenError: (any Error)?
    var access: TidyAccess = .unlocked
    var filingDestination: FolderReference?
    var offeredSuggestions: [CategorySuggestion] = []

    var opened: [URL] { lock.withLock { _opened } }
    var executed: Int { lock.withLock { _executed } }
    var undone: Int { lock.withLock { _undone } }
    var shownInFinder: [FolderID] { lock.withLock { _shownInFinder } }
    var setAsideURLs: [URL] { lock.withLock { _setAside } }
    var reopened: Int { lock.withLock { _reopened } }
    var isHoldingOpen: Bool { lock.withLock { openGate != nil } }
    var isHoldingExecute: Bool { lock.withLock { executeGate != nil } }

    func releaseOpen() { lock.withLock { openGate.take() }?.finish() }
    func releaseExecute() { lock.withLock { executeGate.take() }?.finish() }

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
            filing: PreviewedFiling(destination: filingDestination, options: .standard)
        )
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        lock.withLock { _opened.append(url) }
        if holdsOpen {
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            lock.withLock { openGate = continuation }
            for await _ in stream {}
        }
        if let openError { throw openError }
        return preview(of: url)
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        let url = lock.withLock { folders.first { $0.value.id == id }?.key }
        return try await openFolder(at: url ?? URL(filePath: "/unknown"), origin: .fileImporter)
    }

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        lock.withLock { _executed += 1 }
        if holdsExecute {
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            lock.withLock { executeGate = continuation }
            for await _ in stream {}
        }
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

    func neverMove(relativePath: String) async throws {}
    func tidyAccess() async -> TidyAccess { access }

    func setAside(_ urls: [URL], origin: FolderOrigin) {
        lock.withLock { _setAside += urls }
    }
}

private extension Optional {
    mutating func take() -> Wrapped? {
        defer { self = nil }
        return self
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
        workflow.holdsOpen = true
        let viewModel = MainViewModel(workflow: workflow)

        let opening = Task { await viewModel.open(url: downloads, origin: .drop) }
        while !workflow.isHoldingOpen { await Task.yield() }
        guard case let .scanning(name) = viewModel.state else {
            Issue.record("Expected the scan, got \(viewModel.state)")
            return
        }
        #expect(name == "Downloads")

        await viewModel.tidy()
        await viewModel.undo()
        #expect(workflow.executed == 0)
        #expect(workflow.undone == 0)

        workflow.releaseOpen()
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
        guard case let .undone(_, restored) = viewModel.state else {
            Issue.record("Expected the undone state, got \(viewModel.state)")
            return
        }
        #expect(restored == 2)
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

/// Only what the protocol requires, so the defaults it supplies are the ones
/// in play: no plan inputs to compare, and nothing done with folders set aside.
private final class BareWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _reopens = 0
    let folder = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Downloads"))

    var reopens: Int { lock.withLock { _reopens } }

    private var preview: FolderPreview {
        FolderPreview(folder: folder, plan: EdgeWorkflow.plan(for: folder.url))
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
