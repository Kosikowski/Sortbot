public import Foundation
public import Observation
public import TidyApplication
public import TidyDomain

/// Drives the single window: Drop → Preview → Done.
///
/// The three states are modelled explicitly rather than as a pile of booleans,
/// so an impossible combination (previewing *and* tidying) cannot be expressed.
@MainActor
@Observable
public final class MainViewModel {
    public enum State: Sendable {
        case drop
        case scanning(folderName: String)
        case preview(folder: FolderReference, plan: TidyPlan, folderScopedRuleCount: Int)
        case tidying(folderName: String)
        case done(folder: FolderReference, receipt: TidyReceipt)
        case undone(folder: FolderReference, restoredCount: Int)
        case failure(message: String)
    }

    public private(set) var state: State = .drop
    public private(set) var recentFolders: [RecentFolder] = []
    public private(set) var isDropTargeted = false

    private let workflow: any TidyWorkflowProviding

    public init(workflow: any TidyWorkflowProviding) {
        self.workflow = workflow
    }

    // MARK: Derived presentation values

    public var plan: TidyPlan? {
        if case let .preview(_, plan, _) = state { return plan }
        return nil
    }

    /// Names the rule sources when a folder has its own, so a difference in
    /// behaviour is always explained.
    public var ruleSourceSummary: String? {
        guard case let .preview(folder, _, folderRules) = state, folderRules > 0 else { return nil }
        let rules = folderRules == 1 ? "1 rule" : "\(folderRules) rules"
        return "Using: global rules + \(rules) for \(folder.displayName)"
    }

    /// The primary button's label states exactly what will happen — the button
    /// text is the contract with the user.
    public var primaryActionTitle: String {
        guard let plan else { return "Tidy" }
        let count = plan.movingCount
        return count == 1 ? "Tidy 1 File" : "Tidy \(count) Files"
    }

    public var canTidy: Bool {
        (plan?.movingCount ?? 0) > 0
    }

    public var summary: String? {
        guard let plan else { return nil }
        let selected = plan.movingCount
        let total = plan.candidateCount
        let folders = plan.destinationFolderCount

        guard selected > 0 else {
            return total == 0 ? "This folder has nothing to tidy." : "Nothing selected to move."
        }
        return "\(selected) of \(total) files will move into "
            + (folders == 1 ? "1 folder" : "\(folders) folders")
    }

    // MARK: Loading folders

    public func refreshRecentFolders() async {
        recentFolders = await workflow.recentFolders()
    }

    public func setDropTargeted(_ isTargeted: Bool) {
        isDropTargeted = isTargeted
    }

    public func open(url: URL, origin: FolderOrigin) async {
        state = .scanning(folderName: url.lastPathComponent)
        await load { try await self.workflow.openFolder(at: url, origin: origin) }
    }

    public func openRecent(_ folder: RecentFolder) async {
        state = .scanning(folderName: folder.displayName)
        await load { try await self.workflow.openRecentFolder(id: folder.id) }
    }

    private func load(_ operation: @Sendable () async throws -> FolderPreview) async {
        do {
            let preview = try await operation()
            state = .preview(
                folder: preview.folder,
                plan: preview.plan,
                folderScopedRuleCount: preview.folderScopedRuleCount
            )
        } catch {
            state = .failure(message: Self.describe(error))
        }
        await refreshRecentFolders()
    }

    // MARK: Editing the plan

    public func setSelected(_ isSelected: Bool, entryID: PlanEntry.ID) {
        mutatePlan { $0.setSelected(isSelected, entryID: entryID) }
    }

    public func setSelected(_ isSelected: Bool, groupID: PlanGroup.ID) {
        mutatePlan { $0.setSelected(isSelected, groupID: groupID) }
    }

    public func setResolution(_ resolution: ConflictResolution, entryID: PlanEntry.ID) {
        mutatePlan { $0.setResolution(resolution, entryID: entryID) }
    }

    private func mutatePlan(_ transform: (inout TidyPlan) -> Void) {
        guard case let .preview(folder, plan, folderRules) = state else { return }
        var updated = plan
        transform(&updated)
        state = .preview(folder: folder, plan: updated, folderScopedRuleCount: folderRules)
    }

    // MARK: Running the tidy

    public func tidy() async {
        guard case let .preview(folder, plan, _) = state, plan.movingCount > 0 else { return }
        state = .tidying(folderName: folder.displayName)

        do {
            let receipt = try await workflow.execute(plan: plan, folder: folder)
            state = .done(folder: folder, receipt: receipt)
        } catch {
            state = .failure(message: Self.describe(error))
        }
        await refreshRecentFolders()
    }

    public func undo() async {
        guard case let .done(folder, receipt) = state else { return }

        do {
            let undoReceipt = try await workflow.undo(recordID: receipt.recordID, folder: folder)
            state = .undone(folder: folder, restoredCount: undoReceipt.restoredCount)
        } catch {
            state = .failure(message: Self.describe(error))
        }
    }

    public func startOver() {
        state = .drop
    }

    public func retryAfterFailure() {
        state = .drop
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case let TidyError.folderRefused(reason):
            switch reason {
            case .homeRoot:
                "TidyFolder can't tidy your home folder — choose a folder inside it, like Downloads."
            case .volumeRoot:
                "TidyFolder can't tidy the root of a disk — choose a folder on it instead."
            case .systemLocation, .libraryFolder:
                "TidyFolder can't tidy system folders, which macOS needs to stay as they are."
            case .insideAPackage:
                "That item is an app or a library bundle, not a folder to tidy."
            }
        case TidyError.recordNotFound:
            "That tidy is no longer in the history, so it can't be undone."
        default:
            (error as NSError).localizedDescription
        }
    }
}
