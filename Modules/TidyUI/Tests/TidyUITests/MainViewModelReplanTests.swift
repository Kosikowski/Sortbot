import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Re-plans from scratch, as the real workflow does: every entry comes back
/// ticked and on the default resolution, and an accepted suggestion moves its
/// file out of the unsorted list. Each re-plan can be held and released on its
/// own, so two can be made to finish in either order.
private final class ReplanningWorkflowStub: TidyWorkflowProviding, @unchecked Sendable {
    let folder = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Downloads"))

    private let lock = NSLock()
    private var holdsReopens = false
    private var waiting: [AsyncStream<Void>.Continuation] = []

    var offered: [CategorySuggestion] = []

    var heldReopens: Int { lock.withLock { waiting.count } }

    func holdReopens() {
        lock.withLock { holdsReopens = true }
    }

    /// Lets the re-plan that started `index`-th (from zero) finish.
    func release(_ index: Int) {
        lock.withLock { waiting[index] }.finish()
    }

    func plan(accepting accepted: [String: String] = [:]) -> TidyPlan {
        let clash = PlanEntry(
            candidate: FileCandidate(relativePath: "report.pdf"),
            ruleID: RuleID("builtin.pdfs"),
            destinationDirectory: "PDFs",
            intendedName: "report.pdf",
            numberedName: "report 2.pdf",
            conflict: .existingFile
        )
        let photo = PlanEntry(
            candidate: FileCandidate(relativePath: "photo.png"),
            ruleID: RuleID("builtin.images"),
            destinationDirectory: "Images",
            intendedName: "photo.png"
        )
        let unsorted = ["a.scan", "b.scan"].filter { accepted[$0] == nil }
        let acceptedEntries = ["a.scan", "b.scan"].filter { accepted[$0] != nil }.map {
            PlanEntry(
                candidate: FileCandidate(relativePath: $0),
                ruleID: RuleID("suggestion.Receipts"),
                destinationDirectory: "Receipts",
                intendedName: $0
            )
        }
        var groups = [
            PlanGroup(ruleID: RuleID("builtin.pdfs"), title: "PDFs", entries: [clash]),
            PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: [photo])
        ]
        if !acceptedEntries.isEmpty {
            groups.insert(
                PlanGroup(
                    ruleID: RuleID("suggestion.Receipts"),
                    title: "Receipts",
                    entries: acceptedEntries
                ),
                at: 0
            )
        }
        return TidyPlan(groups: groups, unsorted: unsorted.map { FileCandidate(relativePath: $0) })
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        FolderPreview(folder: folder, plan: plan())
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        FolderPreview(folder: folder, plan: plan())
    }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        let gate: AsyncStream<Void>? = lock.withLock {
            guard holdsReopens else { return nil }
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            waiting.append(continuation)
            return stream
        }
        if let gate {
            for await _ in gate { break }
        }
        return FolderPreview(folder: folder, plan: plan(accepting: accepted))
    }

    func canSuggestCategories() async -> Bool { true }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        offered
    }

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        TidyReceipt(
            recordID: UUID(),
            movedCount: plan.movingCount,
            folderCount: 0,
            failures: [],
            duration: 0
        )
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        UndoReceipt(recordID: recordID, restoredCount: 0, failures: [], state: .fullyUndone)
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
@Suite("A re-plan keeps what the user decided")
struct MainViewModelReplanTests {
    private let first = CategorySuggestion(relativePath: "a.scan", category: .receipt)!
    private let second = CategorySuggestion(relativePath: "b.scan", category: .receipt)!

    private func opened(_ workflow: ReplanningWorkflowStub) async -> MainViewModel {
        workflow.offered = [first, second]
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: workflow.folder.url, origin: .drop)
        while viewModel.isReadingFiles { await Task.yield() }
        return viewModel
    }

    private func entry(_ id: String, in viewModel: MainViewModel) -> PlanEntry? {
        viewModel.plan?.allEntries.first { $0.id == id }
    }

    @Test("A file unticked before a suggestion is accepted stays unticked")
    func untickSurvivesAccept() async {
        let workflow = ReplanningWorkflowStub()
        let viewModel = await opened(workflow)

        viewModel.setSelected(false, entryID: "photo.png")
        await viewModel.accept(first)

        #expect(entry("photo.png", in: viewModel)?.isSelected == false)
        #expect(entry("a.scan", in: viewModel) != nil)
    }

    @Test("A group unticked before Never Move This stays unticked")
    func groupUntickSurvivesNeverMove() async {
        let workflow = ReplanningWorkflowStub()
        let viewModel = await opened(workflow)

        viewModel.setSelected(false, groupID: RuleID("builtin.images"))
        await viewModel.neverMove(FileCandidate(relativePath: "a.scan"))

        #expect(entry("photo.png", in: viewModel)?.isSelected == false)
    }

    @Test("A clash settled by hand stays settled after a re-plan")
    func resolutionSurvivesAccept() async {
        let workflow = ReplanningWorkflowStub()
        let viewModel = await opened(workflow)

        viewModel.setResolution(.skip, entryID: "report.pdf")
        await viewModel.accept(first)

        #expect(entry("report.pdf", in: viewModel)?.resolution == .skip)
        let moving = viewModel.plan?.operations().map(\.sourceRelativePath) ?? []
        #expect(!moving.contains("report.pdf"))
    }

    @Test("Ticking a file again is remembered too")
    func reTickSurvivesAccept() async {
        let workflow = ReplanningWorkflowStub()
        let viewModel = await opened(workflow)

        viewModel.setSelected(false, entryID: "photo.png")
        viewModel.setSelected(true, entryID: "photo.png")
        await viewModel.accept(first)

        #expect(entry("photo.png", in: viewModel)?.isSelected == true)
    }

    @Test("Opening the folder again starts from the plan, not from old choices")
    func reopeningForgetsChoices() async {
        let workflow = ReplanningWorkflowStub()
        let viewModel = await opened(workflow)

        viewModel.setSelected(false, entryID: "photo.png")
        viewModel.startOver()
        await viewModel.open(url: workflow.folder.url, origin: .drop)
        await viewModel.accept(first)

        #expect(entry("photo.png", in: viewModel)?.isSelected == true)
    }

    @Test("A re-plan that returns after a later one does not undo it")
    func staleReplanIsDropped() async {
        let workflow = ReplanningWorkflowStub()
        let viewModel = await opened(workflow)
        workflow.holdReopens()

        let acceptingFirst = Task { await viewModel.accept(first) }
        while workflow.heldReopens < 1 { await Task.yield() }
        let acceptingSecond = Task { await viewModel.accept(second) }
        while workflow.heldReopens < 2 { await Task.yield() }

        workflow.release(1)
        await acceptingSecond.value
        workflow.release(0)
        await acceptingFirst.value

        #expect(entry("a.scan", in: viewModel) != nil)
        #expect(entry("b.scan", in: viewModel) != nil)
        #expect(viewModel.plan?.unsorted.isEmpty == true)
    }
}
