import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Spec 03 §4.2 asks for an expandable plan and spec 04 §4.2 draws it as
/// disclosure rows. What is worth pinning is not the chevron but when a fold
/// survives: a list that sprang back open on every re-plan would be useless on
/// exactly the folders big enough to need folding.
@MainActor
@Suite("Folding a category away")
struct PreviewFoldingTests {
    private let images = RuleID("builtin.images")
    private let videos = RuleID("builtin.videos")

    private func viewModel() -> MainViewModel {
        MainViewModel(workflow: FoldingWorkflowStub())
    }

    @Test("Every group starts open")
    func groupsStartExpanded() {
        let model = viewModel()
        #expect(model.isExpanded(groupID: images))
        #expect(model.collapsedGroupIDs.isEmpty)
    }

    @Test("Folding one group leaves the others alone")
    func foldingIsPerGroup() {
        let model = viewModel()
        model.setExpanded(false, groupID: images)

        #expect(!model.isExpanded(groupID: images))
        #expect(model.isExpanded(groupID: videos))
    }

    @Test("A folded group opens again")
    func foldingReverses() {
        let model = viewModel()
        model.setExpanded(false, groupID: images)
        model.setExpanded(true, groupID: images)

        #expect(model.isExpanded(groupID: images))
        #expect(model.collapsedGroupIDs.isEmpty)
    }

    /// Accepting a suggestion or excluding a file rebuilds the plan. A fold has
    /// to survive that, or it is not worth making.
    @Test("A fold survives a re-plan")
    func foldSurvivesReplan() async {
        let workflow = FoldingWorkflowStub()
        let model = MainViewModel(workflow: workflow)
        await model.open(url: URL(fileURLWithPath: "/tmp/Downloads"), origin: .fileImporter)

        model.setExpanded(false, groupID: images)
        await model.neverMove(FileCandidate(relativePath: "a.png"))

        #expect(!model.isExpanded(groupID: images))
    }

    /// The opposite rule, and the reason collapsed rather than expanded is what
    /// is stored: opening another folder is a fresh plan whose categories the
    /// user has not read yet, and none of them should arrive already hidden.
    @Test("Opening another folder starts every group open again")
    func foldResetsOnAnotherFolder() async {
        let workflow = FoldingWorkflowStub()
        let model = MainViewModel(workflow: workflow)
        await model.open(url: URL(fileURLWithPath: "/tmp/Downloads"), origin: .fileImporter)
        model.setExpanded(false, groupID: images)

        await model.open(url: URL(fileURLWithPath: "/tmp/Desktop"), origin: .fileImporter)

        #expect(model.isExpanded(groupID: images))
    }

    @Test("Starting over forgets what was folded")
    func foldResetsOnStartOver() async {
        let model = viewModel()
        model.setExpanded(false, groupID: images)
        model.startOver()

        #expect(model.collapsedGroupIDs.isEmpty)
    }
}

/// A workflow that previews one fixed plan, so the tests above measure folding
/// and nothing else.
private final class FoldingWorkflowStub: TidyWorkflowProviding, @unchecked Sendable {
    private let folder = FolderReference(
        id: FolderID(),
        url: URL(fileURLWithPath: "/tmp/Downloads")
    )

    private var preview: FolderPreview {
        FolderPreview(
            folder: folder,
            plan: TidyPlan(
                groups: [
                    PlanGroup(
                        ruleID: RuleID("builtin.images"),
                        title: "Images",
                        entries: [
                            PlanEntry(
                                candidate: FileCandidate(relativePath: "a.png"),
                                ruleID: RuleID("builtin.images"),
                                destinationDirectory: "Images",
                                intendedName: "a.png"
                            )
                        ]
                    )
                ]
            )
        )
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview { preview }
    func openRecentFolder(id: FolderID) async throws -> FolderPreview { preview }
    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview { preview }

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

    func canSuggestCategories() async -> Bool { false }
    func suggestions(
        for plan: TidyPlan,
        folder: FolderReference
    ) async -> [CategorySuggestion] { [] }
    func recentFolders() async -> [RecentFolder] { [] }
    func history() async throws -> [TidyRecord] { [] }
    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    func historyWasLost() async -> Bool { false }
    func clearHistory() async throws {}
    func showInFinder(folderID: FolderID) async -> Bool { true }
    func neverMove(relativePath: String) async throws {}
    func tidyAccess() async -> TidyAccess { .unlocked }
}
