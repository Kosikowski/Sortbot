import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Scriptable stand-in that offers remarks about files.
private final class SuggestingWorkflowStub: TidyWorkflowProviding, @unchecked Sendable {
    private let lock = NSLock()

    let folder = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Downloads"))
    var plan = TidyPlan(
        groups: [],
        unsorted: [FileCandidate(relativePath: "scan.pdf")]
    )
    var offered: [CategorySuggestion] = []
    var replannedPlan: TidyPlan?
    var reopenError: (any Error)?
    private(set) var acceptedByReopen: [[String: String]] = []
    private(set) var askedForSuggestions = false
    /// Held open so a test can observe the preview before remarks arrive.
    var gate: AsyncStream<Void>.Continuation?
    private var gateStream: AsyncStream<Void>?

    func holdSuggestions() {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        gateStream = stream
        gate = continuation
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        FolderPreview(folder: folder, plan: plan)
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        FolderPreview(folder: folder, plan: plan)
    }

    var canSuggest = true
    func canSuggestCategories() async -> Bool { canSuggest }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        lock.withLock { askedForSuggestions = true }
        if let gateStream {
            for await _ in gateStream { break }
        }
        return offered
    }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        lock.withLock { acceptedByReopen.append(accepted) }
        if let reopenError { throw reopenError }
        return FolderPreview(folder: folder, plan: replannedPlan ?? plan)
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

private func suggestion(
    _ path: String,
    _ category: DocumentCategory
) -> CategorySuggestion {
    CategorySuggestion(relativePath: path, category: category)!
}

@MainActor
@Suite("Remarks about files in the preview")
struct MainViewModelSuggestionTests {
    private func opened(
        _ workflow: SuggestingWorkflowStub
    ) async -> MainViewModel {
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: workflow.folder.url, origin: .drop)
        return viewModel
    }

    @Test("Remarks arrive after the preview and are offered beside their file")
    func offersSuggestions() async {
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [suggestion("scan.pdf", .receipt)]

        let viewModel = await opened(workflow)
        await Task.yield()
        while viewModel.isReadingFiles { await Task.yield() }

        #expect(viewModel.suggestions.count == 1)
        #expect(viewModel.suggestions[0].destination == "Finance/Receipts")
        #expect(
            viewModel.suggestion(
                forCandidate: FileCandidate(relativePath: "scan.pdf")
            )?.reading == "Looks like a receipt"
        )
    }

    @Test("A Mac that will never have an opinion is not shown as looking for one")
    func noSpinnerWhereThereIsNoModel() async {
        let workflow = SuggestingWorkflowStub()
        workflow.canSuggest = false
        workflow.offered = [suggestion("scan.pdf", .receipt)]

        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }

        // "Looking for anything worth suggesting…" would otherwise sit there
        // until the user moved on, waiting for an answer that never comes.
        #expect(!viewModel.isReadingFiles)
        #expect(viewModel.suggestions.isEmpty)
        #expect(!workflow.askedForSuggestions)
    }

    @Test("The preview is usable before any remark has arrived")
    func previewDoesNotWait() async {
        let workflow = SuggestingWorkflowStub()
        workflow.holdSuggestions()
        workflow.offered = [suggestion("scan.pdf", .receipt)]

        let viewModel = await opened(workflow)

        #expect(viewModel.plan != nil)
        #expect(viewModel.isReadingFiles)
        #expect(viewModel.suggestions.isEmpty)

        workflow.gate?.finish()
    }

    @Test("Accepting one re-plans with it, and stops offering it")
    func acceptingReplans() async {
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [suggestion("scan.pdf", .receipt)]
        workflow.replannedPlan = TidyPlan(
            groups: [
                PlanGroup(
                    ruleID: RuleID("suggestion.Finance/Receipts"),
                    title: "Finance/Receipts",
                    entries: [
                        PlanEntry(
                            candidate: FileCandidate(relativePath: "scan.pdf"),
                            ruleID: RuleID("suggestion.Finance/Receipts"),
                            destinationDirectory: "Finance/Receipts",
                            intendedName: "scan.pdf"
                        )
                    ]
                )
            ],
            unsorted: []
        )

        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }
        await viewModel.accept(viewModel.suggestions[0])

        #expect(workflow.acceptedByReopen == [["scan.pdf": "Finance/Receipts"]])
        #expect(viewModel.suggestions.isEmpty)
        #expect(viewModel.plan?.movingCount == 1)
        #expect(viewModel.plan?.allEntries.first?.destinationDirectory == "Finance/Receipts")
    }

    @Test("A re-plan that fails puts the suggestion back rather than losing it")
    func failedAcceptRestoresTheSuggestion() async {
        struct Scripted: Error {}
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [suggestion("scan.pdf", .receipt)]
        workflow.reopenError = Scripted()

        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }
        await viewModel.accept(viewModel.suggestions[0])

        #expect(viewModel.suggestions.count == 1)
        #expect(viewModel.acceptedSuggestions.isEmpty)
    }

    @Test("Dismissing one stops it being offered, and asks for no re-plan")
    func dismissing() async {
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [suggestion("scan.pdf", .receipt)]

        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }
        viewModel.dismiss(viewModel.suggestions[0])

        #expect(viewModel.suggestions.isEmpty)
        #expect(workflow.acceptedByReopen.isEmpty)
    }

    @Test("Starting over drops every remark and everything accepted")
    func startingOverClears() async {
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [suggestion("scan.pdf", .receipt)]

        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }
        viewModel.startOver()

        #expect(viewModel.suggestions.isEmpty)
        #expect(viewModel.acceptedSuggestions.isEmpty)
        #expect(!viewModel.isReadingFiles)
    }

    @Test("Remarks about a folder the user has left do not attach to the next one")
    func staleSuggestionsAreDropped() async {
        let workflow = SuggestingWorkflowStub()
        workflow.holdSuggestions()
        workflow.offered = [suggestion("scan.pdf", .receipt)]

        let viewModel = await opened(workflow)
        viewModel.startOver()
        workflow.gate?.finish()
        await Task.yield()
        await Task.yield()

        #expect(viewModel.suggestions.isEmpty)
    }

    /// The preview asks for a remark per rendered row, and every checkbox
    /// re-renders every row, so the lookup is an index rather than a scan. It
    /// has to answer exactly as the scan did — including when it misses.
    @Test("Looking a remark up by file answers for both the entry and the candidate")
    func lookupAnswersForBothShapes() async {
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [suggestion("scan.pdf", .receipt)]
        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }

        let found = viewModel.suggestion(forCandidate: FileCandidate(relativePath: "scan.pdf"))

        #expect(found?.destination == "Finance/Receipts")
        #expect(viewModel.suggestion(forCandidate: FileCandidate(relativePath: "other.pdf")) == nil)
        #expect(viewModel.suggestion(forCandidate: FileCandidate(relativePath: "")) == nil)
    }

    @Test("A file that was dismissed stops being found")
    func dismissedFileIsNotFound() async {
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [suggestion("scan.pdf", .receipt)]
        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }

        viewModel.dismiss(viewModel.suggestions[0])

        #expect(viewModel.suggestion(forCandidate: FileCandidate(relativePath: "scan.pdf")) == nil)
    }

    /// Two remarks about one file should not swap places for no visible reason,
    /// which is what an index built last-wins would do.
    @Test("Two remarks about one file resolve to the first, as the scan did")
    func duplicatePathsResolveToTheFirst() async {
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [
            suggestion("scan.pdf", .receipt),
            suggestion("scan.pdf", .invoice)
        ]
        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }

        let found = viewModel.suggestion(forCandidate: FileCandidate(relativePath: "scan.pdf"))

        #expect(found?.category == .receipt)
        #expect(found == viewModel.suggestions.first { $0.relativePath == "scan.pdf" })
    }

    @Test("Starting over leaves nothing to find")
    func startingOverEmptiesTheIndex() async {
        let workflow = SuggestingWorkflowStub()
        workflow.offered = [suggestion("scan.pdf", .receipt)]
        let viewModel = await opened(workflow)
        while viewModel.isReadingFiles { await Task.yield() }

        viewModel.startOver()

        #expect(viewModel.suggestion(forCandidate: FileCandidate(relativePath: "scan.pdf")) == nil)
    }

    @Test("A category with nothing to say never becomes a remark")
    func unknownIsNotASuggestion() {
        #expect(CategorySuggestion(relativePath: "a.pdf", category: .unknown) == nil)
    }
}

@MainActor
@Suite("What the user is told when something fails")
struct FailureMessageTests {
    private struct FailingWorkflow: TidyWorkflowProviding {
        let error: any Error

        func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
            throw error
        }

        func openRecentFolder(id: FolderID) async throws -> FolderPreview { throw error }
        func canSuggestCategories() async -> Bool { true }
        func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] { [] }
        func reopenFolder(
            id: FolderID,
            acceptingSuggestions accepted: [String: String]
        ) async throws -> FolderPreview { throw error }
        func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
            throw error
        }
        func undo(recordID: UUID) async throws -> UndoReceipt { throw error }
        func recentFolders() async -> [RecentFolder] { [] }
        func history() async throws -> [TidyRecord] { [] }
        func unfinishedTidies() async throws -> [TidyIntent] { [] }
        func historyWasLost() async -> Bool { false }
        func clearHistory() async throws {}
    
        func showInFinder(folderID: FolderID) async -> Bool { true }
        func neverMove(relativePath: String) async throws {}
        func tidyAccess() async -> TidyAccess { .unlocked }
    }

    private func message(for error: any Error) async -> String {
        let viewModel = MainViewModel(workflow: FailingWorkflow(error: error))
        await viewModel.open(url: URL(filePath: "/tmp/x"), origin: .drop)
        guard case let .failure(message) = viewModel.state else { return "" }
        return message
    }

    /// A stale grant is an ordinary thing that happens — a folder is renamed, a
    /// disk is unplugged — and the user is the only one who can fix it. Falling
    /// through to NSError told them "The operation couldn't be completed.
    /// (TidyFileSystem.FolderAccessError error 1.)", which is true and useless.
    @Test("Losing access says so, and says what to do about it")
    func accessLostIsExplained() async {
        let message = await message(for: FolderAccessError.accessLost(FolderID()))

        #expect(message.contains("lost access"))
        #expect(message.contains("Open it again"))
        #expect(!message.contains("FolderAccessError"))
    }

    @Test("A folder that was never granted is explained too")
    func notGrantedIsExplained() async {
        let message = await message(for: FolderAccessError.notGranted(FolderID()))

        #expect(message.contains("doesn't have access"))
        #expect(!message.contains("FolderAccessError"))
    }

    @Test("Every refusal reason gets its own wording", arguments: [
        ProtectedLocationReason.homeRoot,
        .volumeRoot,
        .systemLocation,
        .libraryFolder,
        .insideAPackage
    ])
    func everyRefusalIsWorded(reason: ProtectedLocationReason) async {
        let message = await message(for: TidyError.folderRefused(reason))

        #expect(!message.isEmpty)
        #expect(!message.contains("couldn’t be completed"))
        #expect(!message.contains("TidyError"))
    }

    @Test("No predictable failure leaks a type name at the user")
    func noPredictableFailureLeaksTypeNames() async {
        let predictable: [any Error] = [
            FolderAccessError.accessLost(FolderID()),
            FolderAccessError.notGranted(FolderID()),
            TidyError.recordNotFound(UUID()),
            TidyError.folderRefused(.homeRoot)
        ]

        for error in predictable {
            let message = await message(for: error)
            #expect(!message.contains("Error error"), "developer text for \(error)")
        }
    }
}
