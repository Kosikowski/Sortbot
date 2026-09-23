import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Holds `reopenFolder` open so a test can act while a suggestion is being
/// taken up, which is the only moment the race under test exists.
private final class RacingWorkflowStub: TidyWorkflowProviding, @unchecked Sendable {
    enum Failure: Error { case scripted }

    let first = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Downloads"))
    let second = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Desktop"))

    private let lock = NSLock()
    private var startedReopens = 0
    private var gateStream: AsyncStream<Void>?
    private var gate: AsyncStream<Void>.Continuation?

    var plan = TidyPlan(groups: [], unsorted: [FileCandidate(relativePath: "scan.pdf")])
    var replannedPlan: TidyPlan?
    var reopenError: (any Error)?
    var offered: [CategorySuggestion] = []

    var reopenStarted: Int { lock.withLock { startedReopens } }

    func holdReopen() {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        gateStream = stream
        gate = continuation
    }

    func releaseReopen() {
        gate?.finish()
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        FolderPreview(folder: url == second.url ? second : first, plan: plan)
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        FolderPreview(folder: id == second.id ? second : first, plan: plan)
    }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        lock.withLock { startedReopens += 1 }
        if let gateStream {
            for await _ in gateStream { break }
        }
        if let reopenError { throw reopenError }
        return FolderPreview(folder: first, plan: replannedPlan ?? plan)
    }

    func canSuggestCategories() async -> Bool { true }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        folder.id == first.id ? offered : []
    }

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        TidyReceipt(recordID: UUID(), movedCount: 0, folderCount: 0, failures: [], duration: 0)
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        UndoReceipt(recordID: recordID, restoredCount: 0, failures: [], state: .fullyUndone)
    }

    func recentFolders() async -> [RecentFolder] { [] }
    func history() async throws -> [TidyRecord] { [] }
    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    var lostHistory = false
    func historyWasLost() async -> Bool { lostHistory }
    func clearHistory() async throws {}

    func showInFinder(folderID: FolderID) async -> Bool { true }
    func neverMove(relativePath: String) async throws {}
    func tidyAccess() async -> TidyAccess { .unlocked }
}

/// Taking up a suggestion re-plans, and a re-plan takes long enough for the
/// user to cancel or open something else while it runs. Whatever comes back
/// then belongs to a folder they have already left.
@MainActor
@Suite("Taking up a remark while the user moves on")
struct MainViewModelAcceptRaceTests {
    private let suggestion = CategorySuggestion(relativePath: "scan.pdf", category: .receipt)!

    private func opened(_ workflow: RacingWorkflowStub) async -> MainViewModel {
        workflow.offered = [suggestion]
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: workflow.first.url, origin: .drop)
        while viewModel.isReadingFiles { await Task.yield() }
        return viewModel
    }

    /// Waits for the re-plan to actually be in flight, so the test acts in the
    /// window it is about rather than before or after it.
    private func waitForReopen(_ workflow: RacingWorkflowStub) async {
        while workflow.reopenStarted == 0 { await Task.yield() }
    }

    @Test("Cancelling while a remark is being taken up leaves the drop screen alone")
    func cancellingDuringAcceptIsHonoured() async {
        let workflow = RacingWorkflowStub()
        workflow.holdReopen()
        let viewModel = await opened(workflow)

        let accepting = Task { await viewModel.accept(suggestion) }
        await waitForReopen(workflow)
        viewModel.startOver()
        workflow.releaseReopen()
        await accepting.value

        guard case .drop = viewModel.state else {
            Issue.record("cancelled folder came back as \(viewModel.state)")
            return
        }
        #expect(viewModel.suggestions.isEmpty)
        #expect(viewModel.acceptedSuggestions.isEmpty)
    }

    @Test("A folder opened while a remark is being taken up is not clobbered")
    func openingAnotherFolderDuringAcceptIsHonoured() async {
        let workflow = RacingWorkflowStub()
        workflow.holdReopen()
        let viewModel = await opened(workflow)

        let accepting = Task { await viewModel.accept(suggestion) }
        await waitForReopen(workflow)
        await viewModel.open(url: workflow.second.url, origin: .fileImporter)
        workflow.releaseReopen()
        await accepting.value

        guard case let .preview(folder, _, _, _) = viewModel.state else {
            Issue.record("expected the second folder to be previewing, got \(viewModel.state)")
            return
        }
        #expect(folder.id == workflow.second.id)
    }

    /// The failure path puts the row back. That is right while the folder is
    /// still on screen, and wrong once it is not: the remark would reappear
    /// attached to whatever the user opened next.
    @Test("A re-plan that fails after the user has moved on puts nothing back")
    func failedReplanAfterCancelPutsNothingBack() async {
        let workflow = RacingWorkflowStub()
        workflow.reopenError = RacingWorkflowStub.Failure.scripted
        workflow.holdReopen()
        let viewModel = await opened(workflow)

        let accepting = Task { await viewModel.accept(suggestion) }
        await waitForReopen(workflow)
        viewModel.startOver()
        workflow.releaseReopen()
        await accepting.value

        guard case .drop = viewModel.state else {
            Issue.record("a failed re-plan changed the state to \(viewModel.state)")
            return
        }
        #expect(viewModel.suggestions.isEmpty)
        #expect(viewModel.acceptedSuggestions.isEmpty)
    }

    @Test("Taking up a remark with nobody interrupting still re-plans")
    func acceptStillWorks() async {
        let workflow = RacingWorkflowStub()
        workflow.replannedPlan = TidyPlan(
            groups: [],
            unsorted: [FileCandidate(relativePath: "moved.pdf")]
        )
        let viewModel = await opened(workflow)

        await viewModel.accept(suggestion)

        guard case let .preview(folder, plan, _, _) = viewModel.state else {
            Issue.record("expected a re-planned preview, got \(viewModel.state)")
            return
        }
        #expect(folder.id == workflow.first.id)
        #expect(plan.candidateCount == 1)
        #expect(viewModel.suggestions.isEmpty)
        #expect(viewModel.acceptedSuggestions["scan.pdf"] == suggestion.destination)
    }

    @Test("A re-plan that fails while the folder is still open puts the remark back")
    func failedReplanRestoresTheRemark() async {
        let workflow = RacingWorkflowStub()
        workflow.reopenError = RacingWorkflowStub.Failure.scripted
        let viewModel = await opened(workflow)

        await viewModel.accept(suggestion)

        #expect(viewModel.suggestions.map(\.relativePath) == ["scan.pdf"])
        #expect(viewModel.acceptedSuggestions["scan.pdf"] == nil)
        #expect(viewModel.suggestion(forCandidate: FileCandidate(relativePath: "scan.pdf")) != nil)
    }
}
