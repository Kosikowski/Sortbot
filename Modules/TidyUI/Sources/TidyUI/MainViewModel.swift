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
        /// `filing` is what the plan was built against, carried so the tidy
        /// runs against the same answer rather than re-deriving one that may
        /// have changed while the preview sat on screen.
        case preview(
            folder: FolderReference,
            plan: TidyPlan,
            filing: PreviewedFiling,
            folderRules: Set<RuleID>
        )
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
    /// The same remarks keyed by file. The preview asks for one per rendered
    /// row, and every checkbox re-renders all of them, so a scan per row is a
    /// scan per row per click.
    private var suggestionsByPath: [String: CategorySuggestion] = [:]
    public private(set) var isReadingFiles = false
    /// The suggestions the user has taken up, by file. Kept so a re-plan can be
    /// asked for with all of them, and so an accepted one stops being offered.
    public private(set) var acceptedSuggestions: [String: String] = [:]
    /// Something worth saying that is not worth throwing the plan away for.
    ///
    /// Separate from `.failure`: excluding one file going wrong should leave the
    /// user looking at the plan they were reading, not at an error screen where
    /// their preview used to be.
    public private(set) var notice: String?
    /// The folder the previewed plan files into, when it is not the one being
    /// tidied. Nil means in place.
    public private(set) var destinationFolderName: String?

    /// Groups the user has folded away.
    ///
    /// Held here rather than in the view so a fold survives a re-plan:
    /// accepting a suggestion or excluding a file rebuilds the plan, and a list
    /// that sprang back open every time would make folding pointless on exactly
    /// the folders big enough to need it. Collapsed rather than expanded is
    /// what is stored, so a group that appears after a re-plan is open — a
    /// category the user has never seen must not arrive already hidden.
    public private(set) var collapsedGroupIDs: Set<RuleID> = []

    /// The files the user unticked, and the clashes they settled by hand.
    ///
    /// Kept for the same reason as the folds: a re-plan rebuilds every entry
    /// ticked and on the default resolution, and a file the user had excluded
    /// would otherwise be moved by the next Tidy because they accepted a
    /// suggestion about a different one.
    private var deselectedEntryIDs: Set<PlanEntry.ID> = []
    private var chosenResolutions: [PlanEntry.ID: ConflictResolution] = [:]

    /// Counts re-plans, so one that comes back after a later one is dropped
    /// rather than applied over it.
    private var replanGeneration = 0

    /// Whether a tidy may run, as last asked. Nil until the first answer: the
    /// Tidy button then reads as it always does, and the workflow asks again
    /// before anything moves.
    public private(set) var access: TidyAccess?

    /// True while the unlock sheet is up: a tidy was asked for that the free
    /// tidies no longer cover.
    public private(set) var isShowingUnlock = false

    /// The plan the last tidy ran, and the filing it ran against.
    ///
    /// Kept for the receipt, which says where files went — the receipt itself
    /// carries only counts — and for Show in Finder, which opens the folder
    /// they went to rather than the one they came from.
    public private(set) var tidiedPlan: TidyPlan?
    private var tidiedFiling: PreviewedFiling?

    private let workflow: any TidyWorkflowProviding
    private var suggestionTask: Task<Void, Never>?
    private var loadTask: Task<FolderPreview, any Error>?

    public init(workflow: any TidyWorkflowProviding) {
        self.workflow = workflow
    }

    // MARK: Derived presentation values

    public var plan: TidyPlan? {
        if case let .preview(_, plan, _, _) = state { return plan }
        return nil
    }

    /// Which rules made the plan, so a difference in behaviour is always
    /// explained — and, since the line opens them, so the rules are one click
    /// from the plan they made.
    public var ruleSourceSummary: String? {
        guard case let .preview(folder, _, _, folderRules) = state else { return nil }
        let changed = changedListRuleCount
        switch (folderRules.count, changed) {
        case (0, 0):
            return localised("Using: global rules")
        case (0, _):
            let changedText = localised("\(changed) rules")
            return localised("Using: global rules, with \(changedText) changed for \(folder.displayName)")
        case (_, 0):
            let rules = localised("\(folderRules.count) rules")
            return localised("Using: global rules + \(rules) for \(folder.displayName)")
        default:
            let rules = localised("\(folderRules.count) rules")
            let changedText = localised("\(changed) rules")
            return localised(
                "Using: global rules + \(rules) for \(folder.displayName), with \(changedText) changed"
            )
        }
    }

    /// How many rules of the main list the folder on screen has changed for
    /// itself, as its preview said.
    private var changedListRuleCount = 0
    /// What the plan on screen was made from, as its preview said.
    private var shownInputs: PlanInputs?

    /// Where the rule-sources line leads: the folder's own settings when it
    /// differs from the rest in any way, the main list otherwise.
    public var ruleSourcesDestination: SettingsNavigator.Destination? {
        guard case let .preview(folder, _, _, folderRules) = state else { return nil }
        return !folderRules.isEmpty || changedListRuleCount > 0 ? .folder(folder.id) : .rules
    }

    /// The folder on screen, for a rule opened from its plan: a rule that is
    /// not in the main list is this folder's own.
    public var previewedFolderID: FolderID? {
        guard case let .preview(folder, _, _, _) = state else { return nil }
        return folder.id
    }

    /// The primary button's label states exactly what will happen — the button
    /// text is the contract with the user.
    public var primaryActionTitle: String {
        guard let plan else { return localised("Tidy") }
        // Said on the button before it is pressed, so the unlock sheet is never
        // a surprise sprung on someone who thought they were tidying.
        if access == .exhausted { return localised("Unlock to Tidy") }
        return localised("Tidy \(plan.movingCount) Files")
    }

    public var canTidy: Bool {
        (plan?.movingCount ?? 0) > 0
    }

    /// The plan on screen, read the way every layout of the window reads it.
    public var planDigest: PlanDigest? {
        plan.map { PlanDigest(plan: $0, suggestions: suggestions) }
    }

    /// Where the tidy on the receipt put the files.
    public var tidiedFolders: [TidiedFolder] {
        guard case let .done(_, receipt) = state, let tidiedPlan else { return [] }
        return TidiedFolder.list(plan: tidiedPlan, failures: receipt.failures)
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

    /// The recent folders by name, the way the Finder sorts them, for a list
    /// that has to stay put: in recency order, opening a folder would move it
    /// to the top under the pointer. Only the menu bar lists by recency.
    /// Folders sharing a name go by path, so they never swap places.
    public var recentFoldersByName: [RecentFolder] {
        recentFolders.sorted {
            switch $0.displayName.localizedStandardCompare($1.displayName) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.path.localizedStandardCompare($1.path) == .orderedAscending
            }
        }
    }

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

    /// Opens the first of several folders handed over at once, and says so.
    ///
    /// One folder at a time is the shape of the whole flow, so the rest are
    /// let go rather than queued — but not in silence: a person who dropped
    /// three folders and sees one needs telling which, and why.
    public func open(urls: [URL], origin: FolderOrigin) async {
        guard let first = urls.first else { return }
        let rest = Array(urls.dropFirst())
        if !rest.isEmpty {
            workflow.setAside(rest, origin: origin)
        }
        await open(url: first, origin: origin)
        if !rest.isEmpty, case .preview = state {
            notice = localised(
                "Tidy Folders tidies one folder at a time, so it opened only “\(first.lastPathComponent)”."
            )
        }
    }

    public func openRecent(_ folder: RecentFolder) async {
        state = .scanning(folderName: folder.displayName)
        await load { try await self.workflow.openRecentFolder(id: folder.id) }
    }

    /// Reads a folder into a preview.
    ///
    /// Only the newest read may land. A second folder opened while the first is
    /// still being read, or a return to the drop target, cancels the first —
    /// which stops its scan — and whatever it still hands back is dropped
    /// rather than put over the screen the user moved on to.
    private func load(_ operation: @escaping @Sendable () async throws -> FolderPreview) async {
        clearSuggestions()
        // Picks belong to the folder they were made in, and so does a rule
        // being made from them: left open over the next plan, it would save
        // into the folder before.
        pickedForRule = []
        pickAnchor = nil
        ruleEditor = nil
        loadTask?.cancel()
        let task = Task { try await operation() }
        loadTask = task
        do {
            let preview = try await task.value
            guard loadTask == task else { return }
            loadTask = nil
            show(preview)
            startReadingFiles(plan: preview.plan, folder: preview.folder)
            await refreshAccess()
        } catch {
            guard loadTask == task else { return }
            loadTask = nil
            state = .failure(message: FailureMessage.text(for: error))
        }
        await refreshRecentFolders()
    }

    // MARK: Suggestions

    /// Reads the files in the background, so the preview is on screen and usable
    /// while it happens. Nothing here can change the plan.
    private func startReadingFiles(plan: TidyPlan, folder: FolderReference) {
        isReadingFiles = true
        suggestionTask = Task { [weak self, workflow] in
            // Asked before any file is read. On a Mac that will never have an
            // opinion, "Looking for anything worth suggesting…" would otherwise
            // sit there until the user gave up on it.
            guard await workflow.canSuggestCategories() else {
                self?.isReadingFiles = false
                return
            }
            guard !Task.isCancelled else { return }

            let found = await workflow.suggestions(for: plan, folder: folder)
            guard !Task.isCancelled else { return }
            self?.receive(found, for: folder)
        }
    }

    private func receive(_ found: [CategorySuggestion], for folder: FolderReference) {
        isReadingFiles = false
        // Dropped if the user has moved on. A remark about a folder that is no
        // longer open would attach itself to whatever is.
        guard isStillPreviewing(folder) else { return }
        setSuggestions(found.filter { acceptedSuggestions[$0.relativePath] == nil })
    }

    private func clearSuggestions() {
        suggestionTask?.cancel()
        suggestionTask = nil
        setSuggestions([])
        acceptedSuggestions = [:]
        isReadingFiles = false
        // A notice is about the folder that was on screen. Carrying it into the
        // next one would have it explain something the user is no longer looking
        // at. The same goes for where that folder was filing, and for which of
        // its groups were folded away — this runs when a folder is opened or
        // left, never on the re-plan that accepting a suggestion causes.
        notice = nil
        destinationFolderName = nil
        collapsedGroupIDs = []
        deselectedEntryIDs = []
        chosenResolutions = [:]
    }

    /// The only way the remarks change, so the list and its index can never
    /// disagree about what is on offer.
    private func setSuggestions(_ updated: [CategorySuggestion]) {
        suggestions = updated
        // First wins, matching the `first(where:)` this replaced: two remarks
        // about one file would otherwise swap places for no visible reason.
        suggestionsByPath = Dictionary(
            updated.map { ($0.relativePath, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The one place a preview from the workflow becomes what is on screen.
    ///
    /// A funnel rather than three assignments, so the destination shown beside
    /// the plan cannot drift out of step with the plan itself — a label claiming
    /// files stay put while they are filed elsewhere is the worst lie this
    /// screen could tell.
    private func show(_ preview: FolderPreview) {
        destinationFolderName = preview.destinationFolderName
        changedListRuleCount = preview.changedListRuleCount
        shownInputs = preview.inputs
        state = .preview(
            folder: preview.folder,
            plan: preview.plan,
            filing: preview.filing,
            folderRules: preview.folderRuleIDs
        )
    }

    /// Whether the window still shows the folder an in-flight operation was
    /// started for. Anything that comes back for another folder — or after the
    /// user has cancelled — is dropped rather than applied.
    private func isStillPreviewing(_ folder: FolderReference) -> Bool {
        guard case let .preview(current, _, _, _) = state else { return false }
        return current.id == folder.id
    }

    /// Starts a re-plan and returns its number, to be checked when it returns.
    private func beginReplan() -> Int {
        replanGeneration += 1
        return replanGeneration
    }

    /// Whether a re-plan that has just returned is still the one to apply: for
    /// the folder on screen, and not overtaken by a later re-plan of it.
    private func isCurrentReplan(_ generation: Int, of folder: FolderReference) -> Bool {
        generation == replanGeneration && isStillPreviewing(folder)
    }

    /// A re-planned preview, with the user's own ticks and clash choices put
    /// back on it.
    ///
    /// A choice is only put back on an entry that still has a clash. One whose
    /// clash went away with the re-plan would otherwise stay skipped with no
    /// menu left on screen to say so or to change it.
    private func keepingChoices(_ preview: FolderPreview) -> FolderPreview {
        var plan = preview.plan
        for entry in plan.allEntries {
            if deselectedEntryIDs.contains(entry.id) {
                plan.setSelected(false, entryID: entry.id)
            }
            if entry.conflict != nil, let chosen = chosenResolutions[entry.id] {
                plan.setResolution(chosen, entryID: entry.id)
            }
        }
        return FolderPreview(
            folder: preview.folder,
            plan: plan,
            filing: preview.filing,
            folderRuleIDs: preview.folderRuleIDs,
            changedListRuleCount: preview.changedListRuleCount,
            inputs: preview.inputs,
            destinationFolderName: preview.destinationFolderName
        )
    }

    /// Takes up one suggestion, which re-plans so the new destination is checked
    /// for conflicts like any other.
    public func accept(_ suggestion: CategorySuggestion) async {
        guard case let .preview(folder, _, _, _) = state else { return }

        acceptedSuggestions[suggestion.relativePath] = suggestion.destination
        setSuggestions(suggestions.filter { $0.relativePath != suggestion.relativePath })

        let accepted = acceptedSuggestions
        let generation = beginReplan()
        let preview: FolderPreview
        do {
            preview = try await workflow.reopenFolder(id: folder.id, acceptingSuggestions: accepted)
        } catch {
            // Same rule as an arriving remark: nothing that comes back for a
            // folder the user has left may touch what they are looking at now.
            // Nor may it undo a later re-plan, which carries this suggestion
            // too and decides what becomes of it.
            guard isCurrentReplan(generation, of: folder) else { return }
            // The suggestion is put back rather than silently lost, so the row
            // the user clicked does not simply vanish with nothing to show for it.
            acceptedSuggestions[suggestion.relativePath] = nil
            setSuggestions(suggestions + [suggestion])
            return
        }

        // Cancelling mid-flight leaves `.drop`, and opening another folder
        // leaves that folder previewing; reviving this one over either would
        // undo a decision the user has already made. A second suggestion
        // accepted while this one ran asked for a plan with both, and an answer
        // with only this one must not land on top of it.
        guard isCurrentReplan(generation, of: folder) else { return }
        show(keepingChoices(preview))
    }

    /// Plans the folder on screen again after something it was planned with
    /// changed — a rule, an exclusion, where files go.
    ///
    /// The preview is where a person notices a rule they want to change, so a
    /// change made from it has to show in it: without this the plan went on
    /// showing the old rules until the folder was opened again. The same
    /// re-plan an accepted suggestion uses, so ticks and settled clashes
    /// survive, and an answer for a folder the user has left, or one a later
    /// change overtook, is dropped.
    public func planInputsChanged() async {
        guard case let .preview(folder, _, _, _) = state else { return }
        // A change that cannot alter this plan is not worth reading every file
        // in the folder again for.
        if let shown = shownInputs, await workflow.planInputs(forFolder: folder.id) == shown {
            return
        }
        guard isStillPreviewing(folder) else { return }
        let accepted = acceptedSuggestions
        let generation = beginReplan()
        do {
            let preview = try await workflow.reopenFolder(id: folder.id, acceptingSuggestions: accepted)
            guard isCurrentReplan(generation, of: folder) else { return }
            show(keepingChoices(preview))
        } catch let FolderAccessError.notGranted(id) where id == folder.id {
            // Forgotten in Settings. Its plan would still offer a tidy the app
            // no longer holds the folder for.
            guard isCurrentReplan(generation, of: folder) else { return }
            startOver()
        } catch {
            guard isCurrentReplan(generation, of: folder) else { return }
            notice = localised(
                "Your settings changed, but the folder could not be read again to show it: \(FailureMessage.text(for: error))"
            )
        }
    }

    public func dismissNotice() {
        notice = nil
    }

    // MARK: A rule from files in the plan

    /// How a click changes the files picked for a rule, the way the Finder's
    /// list does: alone, ⌘ to add or take away one, ⇧ to take in a run.
    public enum PickModifier: Sendable {
        case alone, toggle
        /// A run from the last file clicked to this one, over the files the
        /// layout shows, in the order it shows them. The plan's own order took
        /// in files in closed groups and behind "more", picked unseen.
        case extend(over: [String])
    }

    /// Files picked in the plan, by path, to make a rule from — unsorted files
    /// or files in a group alike.
    public var pickedForRule: Set<String> = []
    private var pickAnchor: String?

    public func pick(_ path: String, _ modifier: PickModifier) {
        switch modifier {
        case .alone:
            pickedForRule = [path]
            pickAnchor = path
        case .toggle:
            if pickedForRule.remove(path) == nil { pickedForRule.insert(path) }
            pickAnchor = path
        case let .extend(order):
            guard let anchor = pickAnchor,
                  let from = order.firstIndex(of: anchor),
                  let to = order.firstIndex(of: path)
            else { return pick(path, .alone) }
            pickedForRule.formUnion(order[min(from, to) ... max(from, to)])
        }
    }

    /// The files a "Create Rule" asked on this file means: everything picked,
    /// when the file is one of them, or just this one.
    public func ruleTargets(clicked path: String) -> Set<String> {
        pickedForRule.contains(path) ? pickedForRule : [path]
    }

    /// Makes the rule editor, given by the app, which owns the settings it
    /// saves into. Nil where there is none — in previews — and the menu item
    /// that would use it is not shown.
    public var ruleEditorFactory: (@MainActor (RuleSeed, FolderReference, @escaping @MainActor () async -> Void) async -> RuleEditorViewModel)?

    /// The editor open over the plan, when one is.
    public var ruleEditor: RuleEditorViewModel?

    public var canCreateRules: Bool { ruleEditorFactory != nil }

    /// Opens the editor on a rule drafted from these files.
    ///
    /// Whether any of them already sits in a group is passed on, so the rule
    /// is put ahead of the one that has them. Saving goes through the
    /// settings, which re-plan this preview, so the files move into the new
    /// rule's group as soon as it exists.
    public func createRule(from paths: Set<String>) async {
        guard case let .preview(folder, plan, _, folderRules) = state, let factory = ruleEditorFactory else { return }
        let placed = plan.allEntries.filter { paths.contains($0.id) }
        let unsorted = plan.unsorted.filter { paths.contains($0.relativePath) }
        let files = placed.map(\.candidate) + unsorted
        guard !files.isEmpty else { return }

        let seed = RuleSeed.from(
            files,
            checksFirst: !placed.isEmpty,
            heldByFolderRules: placed.count { folderRules.contains($0.ruleID) }
        )
        let editor = await factory(seed, folder) { [weak self] in
            // Picks made since in another folder are that folder's.
            guard let self, self.isStillPreviewing(folder) else { return }
            self.pickedForRule = []
            self.pickAnchor = nil
        }
        // A folder opened while the editor was being made has a plan of its own.
        guard isStillPreviewing(folder) else { return }
        ruleEditor = editor
    }

    public func dismiss(_ suggestion: CategorySuggestion) {
        setSuggestions(suggestions.filter { $0.relativePath != suggestion.relativePath })
    }

    /// Adds a file to the ignore list and re-plans without it.
    ///
    /// Re-planned rather than struck from the list in place, for the same reason
    /// accepting a remark re-plans: a file leaving a group changes what that
    /// group says, and a plan edited in place would start to disagree with the
    /// one the engine would produce.
    public func neverMove(_ candidate: FileCandidate) async {
        guard case let .preview(folder, _, _, _) = state else { return }
        notice = nil

        do {
            try await workflow.neverMove(relativePath: candidate.relativePath)
        } catch {
            guard isStillPreviewing(folder) else { return }
            notice = localised(
                "That file could not be added to the ignore list: \(FailureMessage.text(for: error))"
            )
            return
        }

        let accepted = acceptedSuggestions
        let generation = beginReplan()
        guard let preview = try? await workflow.reopenFolder(
            id: folder.id,
            acceptingSuggestions: accepted
        ) else {
            // The exclusion is saved either way; only the re-read failed. Saying
            // nothing here would leave the file still listed with no sign that
            // it will not move.
            guard isCurrentReplan(generation, of: folder) else { return }
            notice = localised("That file will be left alone. Re-open the folder to see the change.")
            return
        }

        // Same rule as everywhere else: nothing that comes back for a folder the
        // user has left, or after a later re-plan, may touch what they see now.
        guard isCurrentReplan(generation, of: folder) else { return }
        show(keepingChoices(preview))
    }

    /// The remark for one file, for the preview to show beside it.
    public func suggestion(forEntry entry: PlanEntry) -> CategorySuggestion? {
        suggestionsByPath[entry.candidate.relativePath]
    }

    public func suggestion(forCandidate candidate: FileCandidate) -> CategorySuggestion? {
        suggestionsByPath[candidate.relativePath]
    }

    // MARK: Editing the plan

    public func setSelected(_ isSelected: Bool, entryID: PlanEntry.ID) {
        mutatePlan { $0.setSelected(isSelected, entryID: entryID) }
        remember(isSelected, for: [entryID])
    }

    public func setSelected(_ isSelected: Bool, groupID: PlanGroup.ID) {
        mutatePlan { $0.setSelected(isSelected, groupID: groupID) }
        let members = plan?.groups.first { $0.id == groupID }?.entries.map(\.id) ?? []
        remember(isSelected, for: members)
    }

    public func setResolution(_ resolution: ConflictResolution, entryID: PlanEntry.ID) {
        mutatePlan { $0.setResolution(resolution, entryID: entryID) }
        if let applied = plan?.allEntries.first(where: { $0.id == entryID })?.resolution {
            chosenResolutions[entryID] = applied
        }
    }

    private func remember(_ isSelected: Bool, for entryIDs: [PlanEntry.ID]) {
        if isSelected {
            deselectedEntryIDs.subtract(entryIDs)
        } else {
            deselectedEntryIDs.formUnion(entryIDs)
        }
    }

    // MARK: Folding groups

    public func isExpanded(groupID: PlanGroup.ID) -> Bool {
        !collapsedGroupIDs.contains(groupID)
    }

    public func setExpanded(_ isExpanded: Bool, groupID: PlanGroup.ID) {
        if isExpanded {
            collapsedGroupIDs.remove(groupID)
        } else {
            collapsedGroupIDs.insert(groupID)
        }
    }

    private func mutatePlan(_ transform: (inout TidyPlan) -> Void) {
        guard case let .preview(folder, plan, filing, folderRules) = state else { return }
        var updated = plan
        transform(&updated)
        state = .preview(
            folder: folder,
            plan: updated,
            filing: filing,
            folderRules: folderRules
        )
    }

    // MARK: Running the tidy

    public func tidy() async {
        guard case let .preview(folder, plan, filing, folderRules) = state, plan.movingCount > 0
        else { return }
        // Asked from what is already known, before anything awaits: the state
        // below turns to `.tidying` straight away, which is what keeps a second
        // click from starting a second tidy.
        if access == .exhausted {
            isShowingUnlock = true
            return
        }
        // Reading files the tidy is about to move is wasted work, and a remark
        // arriving after the move would be about a file that has gone. Where the
        // files are going stays named, though, for the receipt to say.
        let destination = destinationFolderName
        clearSuggestions()
        destinationFolderName = destination
        tidiedPlan = plan
        tidiedFiling = filing
        state = .tidying(folderName: folder.displayName)

        do {
            // The filing the plan was previewed with, not whatever the
            // settings say now. What the user approved is what runs.
            let receipt = try await workflow.execute(
                plan: plan,
                folder: folder,
                filing: filing
            )
            state = .done(folder: folder, receipt: receipt)
        } catch TidyAccessError.unlockRequired {
            // The workflow keeps the last gate, and it disagreed with the answer
            // held here — the free tidies were used up since it was asked. Back
            // to the plan the user approved, with the unlock on offer.
            state = .preview(
                folder: folder, plan: plan, filing: filing, folderRules: folderRules
            )
            access = .exhausted
            isShowingUnlock = true
            return
        } catch {
            state = .failure(message: FailureMessage.text(for: error))
        }
        await refreshAccess()
        await refreshRecentFolders()
    }

    // MARK: The unlock

    /// Asks again whether a tidy may run: after a folder is read, and after a
    /// tidy or an undo, which use a free tidy up and can give one back.
    public func refreshAccess() async {
        access = await workflow.tidyAccess()
    }

    public func dismissUnlock() {
        isShowingUnlock = false
    }

    /// Asks again when the store's answer changes by itself: a refund, a
    /// purchase a parent approved, one made in Settings or on another Mac.
    /// With the unlock up, the tidy that asked for it runs once it may.
    public func storeDidChange() async {
        if isShowingUnlock {
            await settleUnlock()
        } else {
            await refreshAccess()
        }
    }

    /// Takes the unlock's word for it once bought or restored: asks the gate
    /// again and, if a tidy may run now, puts the sheet away and runs the tidy
    /// that asked for it.
    ///
    /// - Returns: false when the gate still says no — a restore that found
    ///   nothing to restore — so the sheet can say so and stay.
    @discardableResult
    public func settleUnlock() async -> Bool {
        await refreshAccess()
        guard access?.allowsTidy == true else { return false }
        isShowingUnlock = false
        if case .preview = state { await tidy() }
        return true
    }

    /// True when the tidy on screen can still be put back.
    ///
    /// A tidy whose journal write failed moved the files and has nothing on
    /// record saying where from, so there is nothing to undo. The receipt says
    /// so rather than offering a button that can only fail.
    public var canUndoLastTidy: Bool {
        guard case let .done(_, receipt) = state else { return false }
        return receipt.isRecorded
    }

    /// True while an undo from the receipt is under way.
    ///
    /// The receipt stays on screen until the undo returns, and a second click —
    /// or a held ⌘Z — would otherwise start a second undo that finds nothing
    /// left to restore, finishes last, and says "Restored 0 files" over one
    /// that restored them all.
    public private(set) var isUndoing = false

    public func undo() async {
        guard case let .done(folder, receipt) = state, receipt.isRecorded, !isUndoing else {
            return
        }
        isUndoing = true
        defer { isUndoing = false }

        do {
            let undoReceipt = try await workflow.undo(recordID: receipt.recordID)
            state = .undone(folder: folder, restoredCount: undoReceipt.restoredCount)
        } catch {
            state = .failure(message: FailureMessage.text(for: error))
        }
        await refreshAccess()
    }

    /// Opens a Finder window on the folder the files went to: the other folder
    /// when the tidy filed into one, the tidied folder otherwise.
    ///
    /// - Returns: false when the folder can no longer be reached, so the caller
    ///   can say so rather than leave a button that did nothing.
    @discardableResult
    public func revealTidiedFolder() async -> Bool {
        let folder: FolderReference
        switch state {
        case let .done(tidied, _), let .undone(tidied, _): folder = tidied
        default: return false
        }
        return await workflow.showInFinder(folderID: tidiedFiling?.destination?.id ?? folder.id)
    }

    /// Previews the same folder again, from the receipt or after an undo.
    public func tidyAgain() async {
        let folder: FolderReference
        switch state {
        case let .done(tidied, _), let .undone(tidied, _): folder = tidied
        default: return
        }
        state = .scanning(folderName: folder.displayName)
        await load { try await self.workflow.openRecentFolder(id: folder.id) }
    }

    /// Back to the drop target, from wherever the user is.
    ///
    /// One method, not two. "Start over" and "retry after a failure" were
    /// identical to the line, and two names for one behaviour is how they stop
    /// being identical without anyone deciding they should.
    public func startOver() {
        loadTask?.cancel()
        loadTask = nil
        clearSuggestions()
        ruleEditor = nil
        state = .drop
    }
}
