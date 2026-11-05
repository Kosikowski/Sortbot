public import Foundation
public import TidyDomain

/// How the login item stands, in terms the settings window can render.
public struct LoginItemState: Hashable, Sendable {
    public var isOn: Bool
    /// What the user must do, when macOS is waiting on them. `nil` when nothing
    /// is required.
    public var remediation: String?

    public init(isOn: Bool, remediation: String? = nil) {
        self.isOn = isOn
        self.remediation = remediation
    }

    public static let off = LoginItemState(isOn: false)
}

/// Where one folder files what it moves, as its profile shows and edits it.
///
/// `setting` is `nil` when this folder simply follows the global setting — not
/// the same thing as filing in place, and the difference is the whole point:
/// a folder that has never been told otherwise goes on doing whatever every
/// other folder does, changes to that included.
public struct FolderDestination: Hashable, Sendable {
    public let setting: DestinationSetting?
    /// The chosen folder's path, when this folder names one and the app can
    /// still find it. Carried beside the setting because the setting holds only
    /// an id, and a path is what a person recognises.
    public let folderPath: String?

    public var followsGlobal: Bool { setting == nil }

    public init(setting: DestinationSetting?, folderPath: String? = nil) {
        self.setting = setting
        self.folderPath = folderPath
    }

    public static let followingGlobal = FolderDestination(setting: nil)
}

/// A remembered folder as the Folders tab shows it — and as a rule's scope
/// names it.
///
/// Which rules it uses is not carried here: that is each rule's `scope`, read
/// from the same snapshot, so the two cannot disagree.
public struct FolderSummary: Identifiable, Hashable, Sendable {
    public let id: FolderID
    public let displayName: String
    public let path: String
    public let hasLostAccess: Bool
    public let watchPolicy: WatchPolicy
    public let schedule: TidySchedule
    /// Swept into dated folders instead of sorted (spec 03 §5.7).
    public let archivesInsteadOfSorting: Bool
    /// Changes on a network drive often send no event, so watching says so.
    public let isOnNetworkDrive: Bool

    public init(
        id: FolderID,
        displayName: String,
        path: String,
        hasLostAccess: Bool,
        watchPolicy: WatchPolicy = .disabled,
        schedule: TidySchedule = .disabled,
        archivesInsteadOfSorting: Bool = false,
        isOnNetworkDrive: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.hasLostAccess = hasLostAccess
        self.watchPolicy = watchPolicy
        self.schedule = schedule
        self.archivesInsteadOfSorting = archivesInsteadOfSorting
        self.isOnNetworkDrive = isOnNetworkDrive
    }
}

public struct SettingsSnapshot: Sendable {
    public var options: TidyOptions
    public var exclusions: ExclusionPolicy
    /// The whole list, in the order files are checked against it — the kinds
    /// the app shipped with and the rules the user wrote alike, each saying
    /// which folders it applies to.
    public var customRules: [TidyRule]
    public var folders: [FolderSummary]
    public var loginItem: LoginItemState
    public var destination: DestinationSetting
    /// The chosen destination folder, when there is one and the app can still
    /// name it. Carried beside the setting because the setting holds only an id,
    /// and a path is what the user recognises.
    public var destinationFolder: FolderSummary?

    public init(
        options: TidyOptions,
        exclusions: ExclusionPolicy,
        customRules: [TidyRule],
        folders: [FolderSummary],
        loginItem: LoginItemState,
        destination: DestinationSetting = .inPlace,
        destinationFolder: FolderSummary? = nil
    ) {
        self.options = options
        self.exclusions = exclusions
        self.customRules = customRules
        self.folders = folders
        self.loginItem = loginItem
        self.destination = destination
        self.destinationFolder = destinationFolder
    }
}

/// Where a new rule goes in its list. Order is priority: the first rule to
/// claim a file wins.
public enum RulePlacement: Sendable {
    /// After every rule already there, taking only what none of them claims.
    case last
    /// Ahead of every rule already there, so it takes the files they would.
    case first
}

/// What the settings window needs from the rest of the app.
///
/// Settings that more than one window edits are changed by edit, not by value:
/// the store applies the edit to what it holds at that moment. A whole value
/// written back from a window's snapshot carried that window's view of every
/// other field with it, so a "Never Move This" made in the preview, or a file
/// the watch learnt was moved back, vanished the next time Settings saved
/// anything near it.
public protocol SettingsStoring: Sendable {
    func snapshot() async -> SettingsSnapshot
    /// Says that something stored changed — by any window, the menu bar, the
    /// watch or a tidy — so a window showing settings can read them again.
    func changes() -> AsyncStream<Void>
    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws
    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws
    /// Adds a rule where it is to be checked, in one write: added and then
    /// moved, a failure between the two left the rule saved but reported as
    /// not, and saving again made a second copy.
    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws
    /// Puts the list in this order. Order is priority: the first rule to claim a
    /// file wins, so this is how a user says which of two overlapping rules
    /// they meant.
    ///
    /// A rule the order does not name — added somewhere else since the order
    /// was read — keeps its place beside the rule it followed, not the end of
    /// the list: in a first-match list a rule's place is what it does.
    func setCustomRuleOrder(_ ids: [RuleID]) async throws
    /// Replaces a rule the user has edited — its scope included, so editing a
    /// rule given to several folders changes it for every one of them.
    ///
    /// Keyed by the rule's own id, and it keeps its place in the list: order is
    /// priority, so a rule that moved because it was edited would quietly change
    /// which of two overlapping rules claims a file.
    func updateCustomRule(_ rule: TidyRule) async throws
    func deleteCustomRule(id: RuleID) async throws
    /// Switches one of the user's own rules on or off. The example rules ship
    /// off, so this is how they are taken up.
    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws
    /// Puts the list back as the app ships it: the example rules, switched off,
    /// and the sixteen kinds, on, in their original order and folders, every
    /// one for every folder. Rules given to particular folders are in the list
    /// like any other, so they go too.
    func resetRulesToShipped() async throws
    /// Files tidies into the folder being tidied, the default.
    func setDestinationInPlace() async throws
    /// Files tidies into this folder instead. The URL comes from an open panel,
    /// which is itself the grant, so this is also where the bookmark is minted.
    func setDestinationFolder(at url: URL) async throws
    /// Whether each tidy into the chosen folder gets a dated folder of its own.
    func setDestinationIsDated(_ isDated: Bool) async throws
    func forgetFolder(id: FolderID) async throws
    /// Gives one rule of the list to one folder, or takes it away, leaving the
    /// rule itself — and every other folder — exactly as it was.
    ///
    /// Taking a folder out of a rule for every folder leaves the rule on every
    /// other folder the app remembers; see `RuleScope.removing(_:known:)`.
    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws
    /// Sweeps one folder into dated folders instead of sorting it, or stops.
    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws
    /// Changes one folder's watch as the store holds it now. The watch adds to
    /// the policy by itself — a file it learns was moved back — so a policy
    /// written back whole from a window would drop what it learnt meanwhile.
    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws
    /// Where one folder files what it moves, and whether that is its own answer
    /// or the global one.
    func folderDestination(for id: FolderID) async -> FolderDestination
    /// Changes one folder's filing. `nil` hands it back to the global setting,
    /// including changes made to that setting later.
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws
    /// Files tidies of one folder into this folder. The URL comes from an open
    /// panel, which is itself the grant, so this is also where the bookmark is
    /// minted — exactly as choosing the global destination is.
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws
    /// What stands between the user's reminders and the system delivering
    /// them, if anything: permission not given, the system's budget for pending
    /// requests, or a request it refused outright. Nil when they are all in
    /// place. The settings window explains a switch that cannot take effect
    /// rather than leaving it looking as though it did.
    func reminderHint() async -> String?
    /// Returns the state actually achieved, which is not always what was asked:
    /// macOS may require approval, and the user can revoke the item at any time.
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState
    /// Unlocked, free tidies left, or neither — for the settings window to say.
    func tidyAccess() async -> TidyAccess
}

extension SettingsStoring {
    /// Adds a rule at the end of the list.
    public func addCustomRule(_ rule: TidyRule) async throws {
        try await addCustomRule(rule, at: .last)
    }

    /// Nothing to say: a store nothing else writes to.
    public func changes() -> AsyncStream<Void> {
        AsyncStream { $0.finish() }
    }
}

/// A settings write that found nothing to write to.
public enum SettingsWriteError: Error, Equatable, Sendable {
    /// The rule was deleted — in another window, say — since it was opened.
    case ruleNoLongerExists(RuleID)
    /// The folder was forgotten since its settings were opened.
    case folderNoLongerRemembered(FolderID)
}
