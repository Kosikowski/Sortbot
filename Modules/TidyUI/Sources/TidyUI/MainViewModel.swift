public import Foundation
public import Observation
public import TidyApplication
public import TidyDomain
public import TidyIntelligence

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

    /// Remarks about files in the current plan, which arrive after it and may
    /// never arrive at all.
    public private(set) var suggestions: [CategorySuggestion] = []
    public private(set) var isReadingFiles = false
    /// The suggestions the user has taken up, by file. Kept so a re-plan can be
    /// asked for with all of them, and so an accepted one stops being offered.
    public private(set) var acceptedSuggestions: [String: String] = [:]

    private let workflow: any TidyWorkflowProviding
    private var suggestionTask: Task<Void, Never>?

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
        let rules = localised("\(folderRules) rules")
        return localised("Using: global rules + \(rules) for \(folder.displayName)")
    }

    /// The primary button's label states exactly what will happen — the button
    /// text is the contract with the user.
    public var primaryActionTitle: String {
        guard let plan else { return localised("Tidy") }
        return localised("Tidy \(plan.movingCount) Files")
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
            return total == 0
                ? localised("This folder has nothing to tidy.")
                : localised("Nothing selected to move.")
        }
        return localised("\(selected) of \(total) files will move into \(folders) folders")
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
        clearSuggestions()
        do {
            let preview = try await operation()
            state = .preview(
                folder: preview.folder,
                plan: preview.plan,
                folderScopedRuleCount: preview.folderScopedRuleCount
            )
            startReadingFiles(plan: preview.plan, folder: preview.folder)
        } catch {
            state = .failure(message: Self.describe(error))
        }
        await refreshRecentFolders()
    }

    // MARK: Suggestions

    /// Reads the files in the background, so the preview is on screen and usable
    /// while it happens. Nothing here can change the plan.
    private func startReadingFiles(plan: TidyPlan, folder: FolderReference) {
        isReadingFiles = true
        suggestionTask = Task { [weak self, workflow] in
            let found = await workflow.suggestions(for: plan, folder: folder)
            guard !Task.isCancelled else { return }
            self?.receive(found, for: folder)
        }
    }

    private func receive(_ found: [CategorySuggestion], for folder: FolderReference) {
        isReadingFiles = false
        // Dropped if the user has moved on. A remark about a folder that is no
        // longer open would attach itself to whatever is.
        guard case let .preview(current, _, _) = state, current.id == folder.id else { return }
        suggestions = found.filter { acceptedSuggestions[$0.relativePath] == nil }
    }

    private func clearSuggestions() {
        suggestionTask?.cancel()
        suggestionTask = nil
        suggestions = []
        acceptedSuggestions = [:]
        isReadingFiles = false
    }

    /// Takes up one suggestion, which re-plans so the new destination is checked
    /// for conflicts like any other.
    public func accept(_ suggestion: CategorySuggestion) async {
        guard case let .preview(folder, _, _) = state else { return }

        acceptedSuggestions[suggestion.relativePath] = suggestion.destination
        suggestions.removeAll { $0.relativePath == suggestion.relativePath }

        let accepted = acceptedSuggestions
        do {
            let preview = try await workflow.reopenFolder(id: folder.id, acceptingSuggestions: accepted)
            state = .preview(
                folder: preview.folder,
                plan: preview.plan,
                folderScopedRuleCount: preview.folderScopedRuleCount
            )
        } catch {
            // The suggestion is put back rather than silently lost, so the row
            // the user clicked does not simply vanish with nothing to show for it.
            acceptedSuggestions[suggestion.relativePath] = nil
            suggestions.append(suggestion)
        }
    }

    public func dismiss(_ suggestion: CategorySuggestion) {
        suggestions.removeAll { $0.relativePath == suggestion.relativePath }
    }

    /// The remark for one file, for the preview to show beside it.
    public func suggestion(forEntry entry: PlanEntry) -> CategorySuggestion? {
        suggestions.first { $0.relativePath == entry.candidate.relativePath }
    }

    public func suggestion(forCandidate candidate: FileCandidate) -> CategorySuggestion? {
        suggestions.first { $0.relativePath == candidate.relativePath }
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
        // Reading files the tidy is about to move is wasted work, and a remark
        // arriving after the move would be about a file that has gone.
        clearSuggestions()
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
        clearSuggestions()
        state = .drop
    }

    public func retryAfterFailure() {
        clearSuggestions()
        state = .drop
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case let TidyError.folderRefused(reason):
            switch reason {
            case .homeRoot:
                localised(
                    "TidyFolder can't tidy your home folder — choose a folder inside it, like Downloads."
                )
            case .volumeRoot:
                localised("TidyFolder can't tidy the root of a disk — choose a folder on it instead.")
            case .systemLocation, .libraryFolder:
                localised(
                    "TidyFolder can't tidy system folders, which macOS needs to stay as they are."
                )
            case .insideAPackage:
                localised("That item is an app or a library bundle, not a folder to tidy.")
            }
        case TidyError.recordNotFound:
            localised("That tidy is no longer in the history, so it can't be undone.")
        case FolderAccessError.accessLost:
            localised(
                "TidyFolder has lost access to that folder. Open it again to restore access."
            )
        case FolderAccessError.notGranted:
            localised(
                "TidyFolder doesn't have access to that folder. Open it once to grant access."
            )
        default:
            // Anything reaching here is unforeseen, so the system's own wording
            // is the honest thing to show. Every condition the app can predict
            // is named above.
            (error as NSError).localizedDescription
        }
    }
}
