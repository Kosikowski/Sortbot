public import Foundation
public import TidyDomain
public import TidyApplication

/// What one folder does differently from the global rules.
///
/// Empty by default and layered on top rather than replacing anything, so a
/// folder never starts from a blank slate — the failing that makes rule-based
/// organisers hard to adopt.
public struct FolderProfile: Codable, Sendable, Hashable {
    /// Rules that apply to this folder only. They outrank the global ones.
    public var customRules: [TidyRule]
    /// Changes to rules in the global list that apply to this folder only:
    /// switched off here, or filing somewhere else here. Keyed by rule id, so
    /// any rule in the list can be overridden, not only the ones that shipped.
    public var categoryOverrides: [BuiltInCategoryOverride]
    /// Optional so a profile written before watching existed still decodes.
    public var storedWatchPolicy: WatchPolicy?
    /// Optional for the same reason.
    public var storedSchedule: TidySchedule?
    /// Where tidies of this folder file, when that differs from the global
    /// setting (spec 03 §5.3).
    ///
    /// `nil` is not "in place" — it is *follow the global setting*, including
    /// changes made to it later. That is the same rule this folder's rules and
    /// categories follow, and it is what keeps a profile additive rather than a
    /// fresh start: a folder that has never been told otherwise goes on doing
    /// whatever every other folder does.
    public var destination: DestinationSetting?

    public var watchPolicy: WatchPolicy {
        get { storedWatchPolicy ?? .disabled }
        set { storedWatchPolicy = newValue == .disabled ? nil : newValue }
    }

    public var schedule: TidySchedule {
        get { storedSchedule ?? .disabled }
        set { storedSchedule = newValue == .disabled ? nil : newValue }
    }

    public static let empty = FolderProfile()

    public var isEmpty: Bool {
        customRules.isEmpty
            && categoryOverrides.isEmpty
            && watchPolicy == .disabled
            && schedule == .disabled
            && destination == nil
    }

    public init(
        customRules: [TidyRule] = [],
        categoryOverrides: [BuiltInCategoryOverride] = [],
        watchPolicy: WatchPolicy = .disabled,
        schedule: TidySchedule = .disabled,
        destination: DestinationSetting? = nil
    ) {
        self.customRules = customRules
        self.categoryOverrides = categoryOverrides
        self.storedWatchPolicy = watchPolicy == .disabled ? nil : watchPolicy
        self.storedSchedule = schedule == .disabled ? nil : schedule
        self.destination = destination
    }
}

/// A folder the user has granted access to, plus everything remembered about it.
///
/// Keyed by a generated `FolderID`, never by the bookmark blob: bookmark data is
/// refreshed whenever it goes stale, so it cannot be an identity.
public struct RememberedFolder: Codable, Sendable, Identifiable, Hashable {
    public let id: FolderID
    public var bookmark: Data
    /// Shown in the UI and used to recognise the folder when its bookmark can no
    /// longer be resolved.
    public var lastKnownPath: String
    public var displayName: String
    public var lastUsedAt: Date
    public var hasLostAccess: Bool
    /// Optional in storage so a state file written before profiles existed still
    /// decodes; read it through `profile`.
    public var storedProfile: FolderProfile?

    public var profile: FolderProfile {
        get { storedProfile ?? .empty }
        set { storedProfile = newValue.isEmpty ? nil : newValue }
    }

    public init(
        id: FolderID = FolderID(),
        bookmark: Data,
        lastKnownPath: String,
        displayName: String,
        lastUsedAt: Date,
        hasLostAccess: Bool = false,
        profile: FolderProfile = .empty
    ) {
        self.id = id
        self.bookmark = bookmark
        self.lastKnownPath = lastKnownPath
        self.displayName = displayName
        self.lastUsedAt = lastUsedAt
        self.hasLostAccess = hasLostAccess
        self.storedProfile = profile.isEmpty ? nil : profile
    }
}

/// One rule switched on or off, or pointed at another folder, somewhere it is
/// not the global setting — a folder's profile, or (before schema 2) the
/// global settings of a built-in category.
public struct BuiltInCategoryOverride: Codable, Sendable, Hashable {
    public var ruleID: RuleID
    public var isEnabled: Bool
    public var destinationSubpath: String

    public init(ruleID: RuleID, isEnabled: Bool, destinationSubpath: String) {
        self.ruleID = ruleID
        self.isEnabled = isEnabled
        self.destinationSubpath = destinationSubpath
    }
}

public struct AppState: Codable, Sendable {
    public var schemaVersion: Int
    public var options: TidyOptions
    public var exclusions: ExclusionPolicy
    public var customRules: [TidyRule]
    /// Read only to carry settings forward from schema 1, when the sixteen
    /// kinds were fixed categories beside the list with their own switches and
    /// folders. Always empty once loaded: they are rules in `customRules` now.
    public var categoryOverrides: [BuiltInCategoryOverride]
    /// Read only to carry settings forward from schema 1, where the kinds could
    /// be dragged into an order of their own. Always nil once loaded, which
    /// leaves the key out of the file.
    public var categoryOrder: [RuleID]?
    public var folders: [RememberedFolder]
    /// Optional so state written before an alternate destination existed still
    /// decodes. A missing key is the default, which is filing in place.
    public var storedDestination: DestinationSetting?
    /// The tidies that used up one of the free ones, by the id of the record
    /// each wrote. Optional for the same reason as `storedDestination`.
    ///
    /// Ids rather than a count, so a tidy that is undone in full can give its
    /// one back, and giving it back twice cannot give back two.
    public var storedFreeTidies: [UUID]?

    /// Where tidies file what they move.
    public var destination: DestinationSetting {
        get { storedDestination ?? .inPlace }
        set { storedDestination = newValue == .inPlace ? nil : newValue }
    }

    /// The free tidies used so far.
    public var freeTidiesUsed: Set<UUID> {
        Set(storedFreeTidies ?? [])
    }

    /// 2: the sixteen kinds moved into `customRules` as ordinary rules.
    public static let currentSchemaVersion = 2

    /// The state a machine that has never run this app starts from.
    ///
    /// The only difference from an empty one is the example rules, which arrive
    /// switched off. A blank rule list asks the user to invent a rule before
    /// they have seen one; a list of rules that already do something would be
    /// the app making decisions nobody asked for. Disabled examples are neither.
    public static var firstRun: AppState {
        AppState(customRules: ShippedRules.all)
    }

    /// What an app with no usable state falls back to after its state file was
    /// found damaged: the sixteen kinds, so tidying still sorts by kind, and
    /// none of the examples — a user whose rules were destroyed should not
    /// also find examples they may have deleted long ago put back.
    public static var recoveredFromDamage: AppState {
        AppState(customRules: BuiltInCategories.editableRules)
    }

    /// Schema 1 to 2: the sixteen kinds, until now fixed categories checked
    /// after every rule in the user's list, become rules in it — at the end,
    /// which is exactly where they were checked, so every file goes where it
    /// went before the upgrade.
    ///
    /// Whatever the user had changed about the kinds comes with them: switched
    /// off stays off, a folder they chose stays chosen, and an order they had
    /// dragged them into is kept.
    func movingKindsIntoTheList() -> AppState {
        var state = self
        let alreadyThere = customRules.contains {
            $0.id.rawValue.hasPrefix(BuiltInCategories.idPrefix)
        }
        if !alreadyThere {
            let overrides = Dictionary(
                categoryOverrides.map { ($0.ruleID, $0) },
                uniquingKeysWith: { _, last in last }
            )
            let kinds = BuiltInCategories.editableRules.map { rule -> TidyRule in
                guard let override = overrides[rule.id] else { return rule }
                var rule = rule
                rule.isEnabled = override.isEnabled
                rule.destinationSubpath = override.destinationSubpath
                return rule
            }
            state.customRules += Self.ordered(kinds, by: categoryOrder ?? [])
        }
        state.customRules = state.customRules.map(Self.upgradingLargeFiles)
        state.categoryOverrides = []
        state.categoryOrder = nil
        return state
    }

    /// The kinds in a saved order, the ones it does not name keeping their
    /// default places after it — as schema 1 read the order.
    private static func ordered(_ kinds: [TidyRule], by order: [RuleID]) -> [TidyRule] {
        guard !order.isEmpty else { return kinds }
        let position = Dictionary(
            order.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return kinds.enumerated().sorted { left, right in
            let leftPosition = position[left.element.id] ?? (order.count + left.offset)
            let rightPosition = position[right.element.id] ?? (order.count + right.offset)
            return leftPosition < rightPosition
        }
        .map(\.element)
    }

    /// The Large files example as schema 1 seeded it measured a decimal
    /// billion bytes, which the editor cannot show as whole megabytes and so
    /// could not open. Untouched, it becomes the 1024 MB it ships as now;
    /// anything the user changed is theirs and is left alone.
    private static func upgradingLargeFiles(_ rule: TidyRule) -> TidyRule {
        guard rule.id == ExampleRules.largeFiles.id,
              rule.condition == .largerThan(bytes: 1_000_000_000)
        else { return rule }
        var rule = rule
        rule.condition = ExampleRules.largeFiles.condition
        return rule
    }

    public init(
        schemaVersion: Int = AppState.currentSchemaVersion,
        options: TidyOptions = .standard,
        exclusions: ExclusionPolicy = .standard,
        customRules: [TidyRule] = [],
        categoryOverrides: [BuiltInCategoryOverride] = [],
        folders: [RememberedFolder] = [],
        destination: DestinationSetting = .inPlace
    ) {
        self.schemaVersion = schemaVersion
        self.options = options
        self.exclusions = exclusions
        self.customRules = customRules
        self.categoryOverrides = categoryOverrides
        self.folders = folders
        self.storedDestination = destination == .inPlace ? nil : destination
    }

    /// Drops every folder's changes to rules no longer in the list.
    ///
    /// Called wherever rules leave it. Left behind, a change is counted in the
    /// Folders tab but shown nowhere, so it cannot be undone — and when a
    /// restore brings the rule back, it silently switches it off again.
    public mutating func forgettingChangesToMissingRules() {
        let listed = Set(customRules.map(\.id))
        for index in folders.indices {
            var profile = folders[index].profile
            profile.categoryOverrides.removeAll { !listed.contains($0.ruleID) }
            folders[index].profile = profile
        }
    }

    /// The global list as one folder sees it: the folder's own changes to
    /// particular rules — switched off, or filing elsewhere — applied on top.
    public func globalRules(folderOverrides: [BuiltInCategoryOverride] = []) -> [TidyRule] {
        let overrides = Dictionary(
            folderOverrides.map { ($0.ruleID, $0) },
            uniquingKeysWith: { _, last in last }
        )
        return customRules.map { rule -> TidyRule in
            guard let override = overrides[rule.id] else { return rule }
            var rule = rule
            rule.isEnabled = override.isEnabled
            rule.destinationSubpath = override.destinationSubpath
            return rule
        }
    }

    public var ruleSet: RuleSet {
        ruleSet(forFolder: nil)
    }

    /// The rules that apply to one folder: its own rules ahead of the global
    /// list, with its changes to that list applied — which is what makes a
    /// folder's differences additive rather than a fresh start.
    public func ruleSet(forFolder id: FolderID?) -> RuleSet {
        let profile = id.flatMap { folderID in
            folders.first { $0.id == folderID }?.profile
        } ?? .empty

        return RuleSet(
            folderScoped: profile.customRules,
            custom: globalRules(folderOverrides: profile.categoryOverrides),
            // Nothing beyond the list: every kind the app knows is a rule in it.
            builtIn: []
        )
    }

    /// Where a tidy of one folder files, which is the folder's own setting when
    /// it has one and the global setting otherwise.
    ///
    /// The one place that layering is decided, so the preview, the tidy and the
    /// watch cannot each answer it differently — which is the mistake `Filing`
    /// already exists to have stopped once.
    public func destination(forFolder id: FolderID?) -> DestinationSetting {
        let own = id.flatMap { folderID in
            folders.first { $0.id == folderID }?.profile.destination
        }
        return own ?? destination
    }

    /// Most recently used first.
    public var recentFolders: [RememberedFolder] {
        folders.sorted { $0.lastUsedAt > $1.lastUsedAt }
    }

    /// Folders the user asked to be watched.
    public var watchedFolders: [RememberedFolder] {
        folders.filter { $0.profile.watchPolicy.isEnabled }
    }

    /// Folders with a reminder set.
    public var scheduledFolders: [RememberedFolder] {
        folders.filter { $0.profile.schedule.isEnabled }
    }

    /// The subset shown as chips. Capping happens here, at the presentation
    /// boundary, so no grant is lost.
    ///
    /// The folder tidies file *into* is left out. Granting it goes through the
    /// same "remember" as opening a folder to tidy, which stamps it as just
    /// used — so without this it would take the first chip, ahead of every
    /// folder the user actually tidies, and offer to tidy the archive. The
    /// grant is untouched: it is still listed under Folders, and dropping it
    /// still works.
    public var chipFolders: [RememberedFolder] {
        let destinationID = destination.folderID
        return Array(
            recentFolders
                .filter { $0.id != destinationID }
                .prefix(AppStateStore.maximumRecentChips)
        )
    }
}

/// Owns everything the app remembers between launches, and doubles as the
/// bookmark store the sandbox access layer reads from.
public actor AppStateStore: BookmarkStoring {
    /// How many folders the UI offers as one-click chips. This caps the
    /// *display* only: grants are never evicted, because the journal keeps
    /// referring to them and undo resolves the folder through its stored
    /// bookmark. Dropping a grant to keep a list short would quietly make an
    /// older tidy impossible to undo.
    public static let maximumRecentChips = 5

    private let store: JSONDocumentStore<AppState>
    private var state: AppState

    /// Where the unreadable state file was put, when there was one.
    ///
    /// Kept rather than discarded so the app can tell the user their rules and
    /// folders are gone *and* where to look — an empty settings window is the
    /// same shape as a first run, and only one of the two is a loss.
    public private(set) var damagedStateFile: URL?

    public init(directory: URL) throws {
        let store = JSONDocumentStore<AppState>(
            url: directory.appending(path: "state.json", directoryHint: .notDirectory)
        )
        self.store = store

        do {
            // No file at all is a first run, not a loss: that is the one moment
            // the example rules are seeded. The damaged path below deliberately
            // does not seed them — a user whose rules were destroyed should not
            // also find examples they may have deleted long ago put back.
            state = try store.load() ?? AppState.firstRun
        } catch {
            // Starting fresh is the only way forward, but the previous file is
            // kept: it holds every folder grant and rule, and overwriting it
            // would make the loss permanent and silent.
            let preserved: URL?
            do {
                preserved = try store.preserveDamagedFile()
            } catch {
                // No copy was taken, so starting fresh would overwrite the only
                // record of the user's rules the moment anything is saved.
                // Refusing to open leaves the file where a person can rescue it.
                throw RecordStoreError.damagedFileNotPreserved(store.fileURL)
            }
            state = AppState.recoveredFromDamage
            // `preserveDamagedFile` answers nil when there was nothing there,
            // which is a first run rather than a loss — but reaching here means
            // the read failed, so there was something. Named either way, because
            // the alternative is telling the user a file exists that does not.
            damagedStateFile = preserved ?? store.fileURL
        }

        if state.schemaVersion > AppState.currentSchemaVersion {
            // Written by a newer build. Refuse rather than quietly discarding
            // fields this version does not understand.
            throw RecordStoreError.unsupportedSchema(
                found: state.schemaVersion,
                supported: AppState.currentSchemaVersion
            )
        }

        if state.schemaVersion < AppState.currentSchemaVersion {
            // Older. Each version that changed the meaning of what is stored
            // gets its migration here, where the number it was written with is
            // still known — the damaged-file path is for corruption, not for
            // age, and it starts users from nothing.
            if state.schemaVersion < 2 {
                state = state.movingKindsIntoTheList()
            }
            state.schemaVersion = AppState.currentSchemaVersion
            try store.save(state)
        }
    }

    public func currentState() -> AppState {
        state
    }

    /// Applies a change and keeps it only once it is on disk.
    ///
    /// Memory is committed after the save, never before: a state that has moved
    /// on from the file would be written out by the next save that *does* work,
    /// making a divergence nobody was told about permanent.
    public func update(_ transform: @Sendable (inout AppState) -> Void) throws {
        var updated = state
        transform(&updated)
        try store.save(updated)
        state = updated
    }

    // MARK: Folders

    /// Remembers a folder the user just granted, refreshing it if already known.
    @discardableResult
    public func remember(url: URL, bookmark: Data, now: Date) throws -> RememberedFolder {
        let path = url.standardizedFileURL.path
        let folder: RememberedFolder

        // Matched the way the volume matches. The default macOS format is
        // case-insensitive, so opening "~/downloads" after "~/Downloads" made a
        // second remembered folder for one directory — its own id, its own
        // profile, its own watch, and two rows in the Folders tab.
        let match = state.folders.first { Self.isSameFolder($0.lastKnownPath, path) }
        if var existing = match {
            existing.bookmark = bookmark
            existing.lastUsedAt = now
            existing.hasLostAccess = false
            folder = existing
        } else {
            folder = RememberedFolder(
                bookmark: bookmark,
                lastKnownPath: path,
                displayName: url.lastPathComponent,
                lastUsedAt: now
            )
        }

        try update { state in
            state.folders.removeAll {
                $0.id == folder.id || Self.isSameFolder($0.lastKnownPath, path)
            }
            state.folders.append(folder)
        }
        return folder
    }

    /// Whether two remembered paths name the same directory.
    ///
    /// Case-insensitive, like the volume. `ProtectedLocationPolicy` and
    /// `DestinationInventory` both fold case for the same reason and say so.
    private static func isSameFolder(_ one: String, _ other: String) -> Bool {
        one.compare(other, options: .caseInsensitive) == .orderedSame
    }

    // MARK: Profiles

    public func updateProfile(
        for id: FolderID,
        _ transform: @Sendable (inout FolderProfile) -> Void
    ) throws {
        try update { state in
            guard let index = state.folders.firstIndex(where: { $0.id == id }) else { return }
            var profile = state.folders[index].profile
            transform(&profile)
            state.folders[index].profile = profile
        }
    }

    public func profile(for id: FolderID) -> FolderProfile {
        state.folders.first { $0.id == id }?.profile ?? .empty
    }

    public func forgetFolder(id: FolderID) throws {
        try update { state in
            state.folders.removeAll { $0.id == id }
            // A destination the app no longer has a grant for is not a
            // destination. Left set, every later tidy would fail to resolve it
            // and the user would be told their folder is unreachable rather than
            // that they forgot the folder they were filing into.
            if state.destination.folderID == id {
                state.destination = .inPlace
            }
        }
    }

    /// Records that a grant no longer resolves, so the UI can offer to re-open
    /// the folder instead of failing silently.
    public func markAccessLost(id: FolderID) throws {
        try update { state in
            guard let index = state.folders.firstIndex(where: { $0.id == id }) else { return }
            state.folders[index].hasLostAccess = true
        }
    }

    // MARK: Free tidies

    /// Counts a tidy against the free ones. Recording the same tidy twice
    /// counts it once.
    public func recordFreeTidy(_ recordID: UUID) throws {
        guard !state.freeTidiesUsed.contains(recordID) else { return }
        try update { state in
            state.storedFreeTidies = (state.storedFreeTidies ?? []) + [recordID]
        }
    }

    /// Gives back the free tidy a tidy used, when it used one: the tidy was
    /// undone in full, and delivered nothing.
    public func returnFreeTidy(_ recordID: UUID) throws {
        guard state.freeTidiesUsed.contains(recordID) else { return }
        try update { state in
            state.storedFreeTidies?.removeAll { $0 == recordID }
        }
    }

    // MARK: BookmarkStoring

    public func bookmark(for id: FolderID) async -> Data? {
        state.folders.first { $0.id == id }?.bookmark
    }

    public func setBookmark(_ data: Data, for id: FolderID) async throws {
        try update { state in
            guard let index = state.folders.firstIndex(where: { $0.id == id }) else { return }
            state.folders[index].bookmark = data
        }
    }

    /// Clears the unreachable flag and keeps the remembered path in step with
    /// where the folder now is — a rename otherwise leaves the old name in the
    /// chips and in every record written afterwards.
    ///
    /// Writes nothing when neither has changed: this is said after every
    /// resolve, and a save per preview would be a file rewritten for no reason.
    public func markResolved(id: FolderID, at path: String) throws {
        guard let folder = state.folders.first(where: { $0.id == id }) else { return }
        let hasMoved = !path.isEmpty && folder.lastKnownPath != path
        guard folder.hasLostAccess || hasMoved else { return }

        try update { state in
            guard let index = state.folders.firstIndex(where: { $0.id == id }) else { return }
            state.folders[index].hasLostAccess = false
            guard hasMoved else { return }
            state.folders[index].lastKnownPath = path
            state.folders[index].displayName = URL(fileURLWithPath: path).lastPathComponent
        }
    }
}
