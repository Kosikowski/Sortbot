import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Opens folders on command: each read waits until the test releases it, so
/// two reads can be made to finish in either order.
private final class GatedOpenWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var gates: [URL: AsyncStream<Void>.Continuation] = [:]
    private var _cancelled: [URL] = []

    var destinationFolderName: String?

    var cancelled: [URL] { lock.withLock { _cancelled } }

    func isWaiting(for url: URL) -> Bool {
        lock.withLock { gates[url] != nil }
    }

    func release(_ url: URL) {
        lock.withLock { gates.removeValue(forKey: url) }?.finish()
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        lock.withLock { gates[url] = continuation }
        for await _ in stream { break }
        if Task.isCancelled {
            lock.withLock { _cancelled.append(url) }
            throw CancellationError()
        }
        let folder = FolderReference(id: FolderID(), url: url)
        let entry = PlanEntry(
            candidate: FileCandidate(relativePath: "\(url.lastPathComponent).png"),
            ruleID: RuleID("builtin.images"),
            destinationDirectory: "Images",
            intendedName: "\(url.lastPathComponent).png"
        )
        return FolderPreview(
            folder: folder,
            plan: TidyPlan(groups: [
                PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: [entry])
            ]),
            destinationFolderName: destinationFolderName
        )
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        throw CancellationError()
    }

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        TidyReceipt(
            recordID: UUID(),
            movedCount: plan.movingCount,
            folderCount: 1,
            failures: [],
            duration: 0
        )
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        UndoReceipt(recordID: recordID, restoredCount: 0, failures: [], state: .fullyUndone)
    }

    func canSuggestCategories() async -> Bool { false }
    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        []
    }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        throw CancellationError()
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
@Suite("Reading a folder while the user moves on")
struct MainViewModelLoadRaceTests {
    private let downloads = URL(filePath: "/Users/tester/Downloads")
    private let desktop = URL(filePath: "/Users/tester/Desktop")

    private func waitUntilReading(_ url: URL, in workflow: GatedOpenWorkflow) async {
        while !workflow.isWaiting(for: url) { await Task.yield() }
    }

    private func shownFolder(_ viewModel: MainViewModel) -> URL? {
        guard case let .preview(folder, _, _, _) = viewModel.state else { return nil }
        return folder.url
    }

    @Test("A folder opened while another is still being read is the one shown")
    func newerReadWins() async {
        let workflow = GatedOpenWorkflow()
        let viewModel = MainViewModel(workflow: workflow)

        let first = Task { await viewModel.open(url: downloads, origin: .drop) }
        await waitUntilReading(downloads, in: workflow)
        let second = Task { await viewModel.open(url: desktop, origin: .drop) }
        await waitUntilReading(desktop, in: workflow)

        workflow.release(desktop)
        await second.value
        workflow.release(downloads)
        await first.value

        #expect(shownFolder(viewModel) == desktop)
        #expect(workflow.cancelled == [downloads])
    }

    @Test("Going back to the drop target stops the read, and nothing lands on it later")
    func startOverCancelsTheRead() async {
        let workflow = GatedOpenWorkflow()
        let viewModel = MainViewModel(workflow: workflow)

        let opening = Task { await viewModel.open(url: downloads, origin: .drop) }
        await waitUntilReading(downloads, in: workflow)
        viewModel.startOver()
        workflow.release(downloads)
        await opening.value

        guard case .drop = viewModel.state else {
            Issue.record("Expected the drop target, got \(viewModel.state)")
            return
        }
        #expect(workflow.cancelled == [downloads])
    }

    @Test("Where the files went is still named on the receipt")
    func destinationSurvivesTheTidy() async {
        let workflow = GatedOpenWorkflow()
        workflow.destinationFolderName = "Sorted"
        let viewModel = MainViewModel(workflow: workflow)

        let opening = Task { await viewModel.open(url: downloads, origin: .drop) }
        await waitUntilReading(downloads, in: workflow)
        workflow.release(downloads)
        await opening.value
        await viewModel.tidy()

        guard case .done = viewModel.state else {
            Issue.record("Expected the receipt")
            return
        }
        #expect(viewModel.destinationFolderName == "Sorted")
    }
}
