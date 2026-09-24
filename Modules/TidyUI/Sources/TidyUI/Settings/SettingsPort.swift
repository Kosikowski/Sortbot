public import Foundation
public import TidyDomain

/// A built-in category as the user can edit it: switched off, renamed, reordered
/// — but never rewritten, because its matching rules are what make it reliable.
public struct CategorySetting: Identifiable, Hashable, Sendable {
    public let id: RuleID
    public let name: String
    public var isEnabled: Bool
    public var destinationSubpath: String

    public init(id: RuleID, name: String, isEnabled: Bool, destinationSubpath: String) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.destinationSubpath = destinationSubpath
    }
}

/// A built-in category as one folder sees it.
///
/// Carries whether *this folder* is the reason it reads as it does, because the
/// difference matters to the person editing it: an inherited setting changes
/// when they change it everywhere, and an overridden one has stopped listening.
public struct FolderCategorySetting: Identifiable, Hashable, Sendable {
    public let setting: CategorySetting
    /// True when this folder overrides the global setting for the category.
    public let isOverridden: Bool

    public var id: RuleID { setting.id }

    public init(setting: CategorySetting, isOverridden: Bool) {
        self.setting = setting
        self.isOverridden = isOverridden
    }
}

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

/// A remembered folder as the Folders tab shows it, including how much it does
/// differently from the global rules.
public struct FolderSummary: Identifiable, Hashable, Sendable {
    public let id: FolderID
    public let displayName: String
    public let path: String
    public let hasLostAccess: Bool
    public let ownRuleCount: Int
    public let ownCategoryOverrideCount: Int
    public let watchPolicy: WatchPolicy
    public let schedule: TidySchedule

    public var usesGlobalRulesOnly: Bool {
        ownRuleCount == 0 && ownCategoryOverrideCount == 0
    }

    public init(
        id: FolderID,
        displayName: String,
        path: String,
        hasLostAccess: Bool,
        ownRuleCount: Int = 0,
        ownCategoryOverrideCount: Int = 0,
        watchPolicy: WatchPolicy = .disabled,
        schedule: TidySchedule = .disabled
    ) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.hasLostAccess = hasLostAccess
        self.ownRuleCount = ownRuleCount
        self.ownCategoryOverrideCount = ownCategoryOverrideCount
        self.watchPolicy = watchPolicy
        self.schedule = schedule
    }
}

public struct SettingsSnapshot: Sendable {
    public var options: TidyOptions
    public var exclusions: ExclusionPolicy
    public var categories: [CategorySetting]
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
        categories: [CategorySetting],
        customRules: [TidyRule],
        folders: [FolderSummary],
        loginItem: LoginItemState,
        destination: DestinationSetting = .inPlace,
        destinationFolder: FolderSummary? = nil
    ) {
        self.options = options
        self.exclusions = exclusions
        self.categories = categories
        self.customRules = customRules
        self.folders = folders
        self.loginItem = loginItem
        self.destination = destination
        self.destinationFolder = destinationFolder
    }
}

/// What the settings window needs from the rest of the app.
public protocol SettingsStoring: Sendable {
    func snapshot() async -> SettingsSnapshot
    func setOptions(_ options: TidyOptions) async throws
    func setExclusions(_ exclusions: ExclusionPolicy) async throws
    func setCategory(_ setting: CategorySetting) async throws
    func addCustomRule(_ rule: TidyRule) async throws
    /// Puts the user's own rules in this order, either side of the built-in
    /// block. Order is priority: the first rule to claim a file wins, so this is
    /// how a user says which of two overlapping rules they meant — and whether
    /// a rule goes ahead of the built-in ones or only catches what they leave.
    func arrangeCustomRules(before: [RuleID], after: [RuleID]) async throws
    /// Replaces a rule the user has edited.
    ///
    /// Keyed by the rule's own id, and it keeps its place in the list: order is
    /// priority, so a rule that moved because it was edited would quietly change
    /// which of two overlapping rules claims a file.
    func updateCustomRule(_ rule: TidyRule) async throws
    func deleteCustomRule(id: RuleID) async throws
    /// Switches one of the user's own rules on or off. The example rules ship
    /// off, so this is how they are taken up.
    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws
    /// Puts the global rules back as the app ships them: the example rules,
    /// switched off, in place of the user's own, and every category on, in its
    /// own folder and its original place. A folder's own rules are left alone —
    /// they belong to that folder's profile, not to this list.
    func resetRulesToShipped() async throws
    /// Files tidies into the folder being tidied, the default.
    func setDestinationInPlace() async throws
    /// Files tidies into this folder instead. The URL comes from an open panel,
    /// which is itself the grant, so this is also where the bookmark is minted.
    func setDestinationFolder(at url: URL) async throws
    /// Whether each tidy into the chosen folder gets a dated folder of its own.
    func setDestinationIsDated(_ isDated: Bool) async throws
    func forgetFolder(id: FolderID) async throws
    /// The rules that apply to one folder alone.
    func folderRules(for id: FolderID) async -> [TidyRule]
    /// The built-in categories as one folder sees them: the global settings with
    /// that folder's own layered on top, each saying which it is.
    func folderCategories(for id: FolderID) async -> [FolderCategorySetting]
    /// Changes a category for this folder alone, leaving every other folder as
    /// it was.
    func setFolderCategory(_ setting: CategorySetting, for id: FolderID) async throws
    /// Drops this folder's override, so the category follows the global setting
    /// again — including changes made to it later.
    func clearFolderCategory(_ ruleID: RuleID, for id: FolderID) async throws
    func addFolderRule(_ rule: TidyRule, to id: FolderID) async throws
    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws
    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws
    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws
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
