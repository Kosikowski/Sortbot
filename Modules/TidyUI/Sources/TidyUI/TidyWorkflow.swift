public import Foundation
public import TidyApplication
public import TidyDomain

/// A folder the app offers as a one-click shortcut.
public struct RecentFolder: Hashable, Sendable, Identifiable {
    public let id: FolderID
    public let displayName: String
    public let path: String
    public let hasLostAccess: Bool

    public init(id: FolderID, displayName: String, path: String, hasLostAccess: Bool) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.hasLostAccess = hasLostAccess
    }
}

/// How the app came by a folder URL.
///
/// It matters for more than bookkeeping: whether the system already started the
/// URL's security scope depends on where it came from, and the grant has to be
/// balanced accordingly — a stop too many takes access away, one too few leaks
/// a scope toward the system's cap.
public enum FolderOrigin: Hashable, Sendable {
    /// Dropped on the main window, through AppKit (`FolderDropWindow`).
    /// Arrives started, and owes one stop.
    case drop
    /// SwiftUI's `fileImporter`, which never starts the scope, even on macOS.
    case fileImporter
    /// The Finder, the Dock or a service, through `application(_:open:)`.
    /// Arrives started, and owes one stop.
    case finder
}

/// Everything the UI needs from the rest of the app.
///
/// Declared here rather than in the lower layers so the view model can be driven
/// entirely by a test double — no file system, no sandbox, no timing.
public protocol TidyWorkflowProviding: Sendable {
    /// Grants access to a folder the user picked or dropped, then previews it.
    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview
    /// Previews a folder the app already has a grant for.
    func openRecentFolder(id: FolderID) async throws -> FolderPreview
    /// What a plan of this folder would be made from now, or nil when that
    /// cannot be said — the folder forgotten, or where it files unresolved —
    /// and the folder has to be read again to find out.
    func planInputs(forFolder id: FolderID) async -> PlanInputs?
    /// Runs a plan against the filing it was previewed with.
    ///
    /// The filing is a parameter rather than something this reads for itself:
    /// the plan's paths were fixed when it was made, and re-deriving where they
    /// go is how a tidy came to file somewhere the approved preview denied.
    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt
    /// Puts one tidy back, named only by the id of the record it wrote.
    ///
    /// One method rather than one per caller. A tidy that filed into a second
    /// folder can only be undone by reading *that* folder, and which folders
    /// those are is written in the record — so resolving them is the workflow's
    /// job, not something each screen should be trusted to get right from
    /// whatever reference it happens to be holding. The receipt screen used to
    /// pass its own folder and no destination, which refused every cross-folder
    /// undo it was asked for.
    func undo(recordID: UUID) async throws -> UndoReceipt
    /// Whether this Mac can venture an opinion about a file at all.
    ///
    /// Asked before the preview says it is looking: on a Mac with no Apple
    /// Intelligence the answer will never arrive, and "Looking for anything
    /// worth suggesting…" would sit there until the user moved on.
    func canSuggestCategories() async -> Bool
    /// What the app has to say about the files in a plan, if anything. Separate
    /// from the preview because it is slow and optional: the preview must be on
    /// screen and usable long before any of this arrives, and a folder where it
    /// never arrives is a folder that simply has no remarks.
    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion]
    /// Re-previews with the suggestions the user accepted, so the accepted
    /// destinations go through conflict resolution like everything else.
    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview
    func recentFolders() async -> [RecentFolder]
    func history() async throws -> [TidyRecord]
    /// Tidies that were written down as about to happen and never finished,
    /// because the app stopped between the first move and the record. Shown
    /// beside the history so a folder that was rearranged mid-tidy says so
    /// instead of leaving a gap the user has to notice for themselves.
    func unfinishedTidies() async throws -> [TidyIntent]
    /// True when the journal on disk could not be read, so every past tidy is
    /// gone rather than never having happened. The history says so instead of
    /// showing an empty list, which is the same shape and a different fact.
    func historyWasLost() async -> Bool
    func clearHistory() async throws
    /// Opens a Finder window on a folder the app has a grant for. Returns false
    /// when it can no longer be reached, so the caller can say so rather than
    /// leaving a button that silently does nothing.
    func showInFinder(folderID: FolderID) async -> Bool
    /// Adds a file to the ignore list, so no tidy proposes moving it again.
    func neverMove(relativePath: String) async throws
    /// Both files of an entry's name clash as they are on disk, for the person
    /// settling it — nil when they cannot be read, and the comparison makes do
    /// with what the plan knows.
    ///
    /// Given the filing the plan was previewed with, as a tidy is: the file in
    /// the way is where this plan would have filed, not wherever filing points
    /// now.
    func clashComparison(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> ClashComparison?
    /// Whether the two files of an entry's clash hold the same bytes, or nil
    /// when that cannot be told without downloading one.
    func clashHasSameContents(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> Bool?
    /// Whether a tidy may run now: unlocked, free ones left, or neither.
    ///
    /// Waits for the store's first answer rather than guessing while it has
    /// not given one: "not answered yet" is not "not bought", and treating it
    /// as such shows a paying customer the paywall.
    func tidyAccess() async -> TidyAccess
    /// Lets go of folders that were handed over and are not being opened.
    ///
    /// A dropped URL arrives holding a sandbox scope; one that is set aside
    /// still has to give it back, or every extra folder in a drop leaks one.
    func setAside(_ urls: [URL], origin: FolderOrigin)
}

extension TidyWorkflowProviding {
    public func setAside(_ urls: [URL], origin: FolderOrigin) {}

    /// Not known, so every settings change reads the folder again.
    public func planInputs(forFolder id: FolderID) async -> PlanInputs? { nil }

    /// Nothing read: the comparison shows what the plan knows.
    public func clashComparison(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> ClashComparison? { nil }

    /// Not known, so the comparison never calls the two the same.
    public func clashHasSameContents(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> Bool? { nil }
}

/// What a plan was made from besides the files in the folder: the rules as
/// the folder sees them, what is left alone, and how and where it files.
///
/// Compared before a settings change reads the folder on screen again. A
/// change that leaves these as they were — watching another folder, a
/// reminder — cannot alter the plan, and a folder read in full for every
/// click of such a switch was a disk scan per click.
public struct PlanInputs: Hashable, Sendable {
    let rules: RuleSet
    let exclusions: ExclusionPolicy
    let destination: FolderReference?
    let options: TidyOptions
    /// What the preview says about the rules, beside the plan. A rule given to
    /// another folder leaves this folder's rules as they were but changes the
    /// "of" in "3 of 18", and a line left saying 17 would be wrong.
    let ruleUse: RuleUse
    /// The folder's watch, whose grace period and files moved back the plan
    /// leaves alone: a longer grace period, or a file found moved back, changes
    /// what the plan on screen would move.
    let watch: WatchPolicy

    public init(
        rules: RuleSet,
        exclusions: ExclusionPolicy,
        destination: FolderReference?,
        options: TidyOptions,
        ruleUse: RuleUse = .everyRule,
        watch: WatchPolicy = .disabled
    ) {
        self.rules = rules
        self.exclusions = exclusions
        self.destination = destination
        self.options = options
        self.ruleUse = ruleUse
        self.watch = watch
    }
}

/// The filing a preview was built against, carried on the preview and handed
/// back to the tidy unread.
///
/// Opaque to the window on purpose: it has no business knowing where files go,
/// only that the tidy must run against the same answer the preview was shown
/// for. `execute` used to re-derive this from the settings as they stood when
/// Tidy was pressed, so changing the destination while a preview was on screen
/// sent the files somewhere the approved plan denied — and the plan's own paths
/// were already fixed against the old answer, which is what made the two
/// disagree silently.
public struct PreviewedFiling: Sendable {
    public let destination: FolderReference?
    public let options: TidyOptions

    public init(destination: FolderReference?, options: TidyOptions) {
        self.destination = destination
        self.options = options
    }
}

public struct FolderPreview: Sendable {
    public let folder: FolderReference
    public let plan: TidyPlan
    /// What this plan was built against, so the tidy cannot use anything else.
    public let filing: PreviewedFiling
    /// How many of the list's rules this folder uses. The preview says,
    /// because a folder quietly behaving differently from the rest is exactly
    /// the kind of surprise this app is built to avoid.
    public let ruleUse: RuleUse
    /// What the plan was made from, when the workflow says. Nil is not known,
    /// and every settings change then reads the folder again.
    public let inputs: PlanInputs?
    /// The folder these files are filed into, when it is not the folder being
    /// tidied. Nil is the default and means in place.
    ///
    /// The preview says which, because "tidy this folder" and "move everything
    /// out of this folder" are different enough that the user must not have to
    /// infer the difference from the plan's paths.
    public let destinationFolderName: String?

    public init(
        folder: FolderReference,
        plan: TidyPlan,
        filing: PreviewedFiling = PreviewedFiling(destination: nil, options: .standard),
        ruleUse: RuleUse = .everyRule,
        inputs: PlanInputs? = nil,
        destinationFolderName: String? = nil
    ) {
        self.folder = folder
        self.plan = plan
        self.filing = filing
        self.ruleUse = ruleUse
        self.inputs = inputs
        self.destinationFolderName = destinationFolderName
    }
}

/// How much of the rule list one folder's plan was made with.
///
/// Counts of rules that are switched on: one switched off applies to nothing,
/// and the plan must not say it is using it.
public struct RuleUse: Hashable, Sendable {
    /// Rules switched on that apply to this folder.
    public let applied: Int
    /// Rules switched on in the whole list, whichever folders they apply to.
    public let listed: Int
    /// Whether the folder is swept into dated folders instead of sorted, which
    /// takes every file ahead of any rule.
    public let sweeps: Bool

    public init(applied: Int, listed: Int, sweeps: Bool = false) {
        self.applied = applied
        self.listed = listed
        self.sweeps = sweeps
    }

    /// Every rule, and no sweep: nothing about this folder is different.
    public static let everyRule = RuleUse(applied: 0, listed: 0)

    /// Whether this folder does anything another folder would not.
    public var differs: Bool {
        sweeps || applied < listed
    }

    /// The counts for one folder, from the list and the rules it resolved to.
    public static func counting(
        list: [TidyRule],
        folder: FolderID,
        sweeps: Bool
    ) -> RuleUse {
        let enabled = list.filter(\.isEnabled)
        return RuleUse(
            applied: enabled.count { $0.scope.includes(folder) },
            listed: enabled.count,
            sweeps: sweeps
        )
    }
}
