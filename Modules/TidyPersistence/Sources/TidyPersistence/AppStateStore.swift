public import Foundation
public import TidyDomain
public import TidyApplication

/// What one folder does differently from every other.
///
/// Empty by default and layered on top rather than replacing anything, so a
/// folder never starts from a blank slate — the failing that makes rule-based
/// organisers hard to adopt. Which rules a folder uses is not here: a rule says
/// which folders it applies to (`TidyRule.scope`), so that one rule can never
/// become two diverging copies.
public struct FolderProfile: Codable, Sendable, Hashable {
    /// Optional so a profile written before watching existed still decodes.
    public var storedWatchPolicy: WatchPolicy?
    /// Optional for the same reason.
    public var storedSchedule: TidySchedule?
    /// Where tidies of this folder file, when that differs from the global
    /// setting (spec 03 §5.3).
    ///
    /// `nil` is not "in place" — it is *follow the global setting*, including
    /// changes made to it later. That is what keeps a profile additive rather
    /// than a fresh start: a folder that has never been told otherwise goes on
    /// doing whatever every other folder does.
    public var destination: DestinationSetting?
    /// Whether this folder is swept into dated folders instead of being sorted
    /// by kind (spec 03 §5.7). Optional so a profile written before it existed
    /// still decodes.
    ///
    /// A switch on the folder rather than a rule in the list, because the sweep
    /// takes every file: it only means anything checked ahead of every rule,
    /// and a rule in the list can be dragged below the ones it has to beat.
    public var storedArchivesInsteadOfSorting: Bool?

    public var archivesInsteadOfSorting: Bool {
        get { storedArchivesInsteadOfSorting ?? false }
        set { storedArchivesInsteadOfSorting = newValue ? true : nil }
    }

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
        watchPolicy == .disabled
            && schedule == .disabled
            && destination == nil
            && !archivesInsteadOfSorting
    }

    public init(
        watchPolicy: WatchPolicy = .disabled,
        schedule: TidySchedule = .disabled,
        destination: DestinationSetting? = nil,
        archivesInsteadOfSorting: Bool = false
    ) {
        self.storedWatchPolicy = watchPolicy == .disabled ? nil : watchPolicy
        self.storedSchedule = schedule == .disabled ? nil : schedule
        self.destination = destination
        self.storedArchivesInsteadOfSorting = archivesInsteadOfSorting ? true : nil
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
    /// The directory's own identity on its volume — the same after a rename or
    /// a move within the volume, when its path is not. Nil where the volume
    /// gives none, and for a folder not handed over since this was recorded.
    public var identity: String?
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
        identity: String? = nil,
        profile: FolderProfile = .empty
    ) {
        self.id = id
        self.bookmark = bookmark
        self.lastKnownPath = lastKnownPath
        self.displayName = displayName
        self.lastUsedAt = lastUsedAt
        self.hasLostAccess = hasLostAccess
        self.identity = identity
        self.storedProfile = profile.isEmpty ? nil : profile
    }
}

public struct AppState: Codable, Sendable {
    public var schemaVersion: Int
    public var options: TidyOptions
    public var exclusions: ExclusionPolicy
    /// The whole rule list, in the order files are checked against it: the
    /// sixteen kinds the app ships with and the user's own rules alike, each
    /// saying which folders it applies to.
    public var customRules: [TidyRule]
    public var folders: [RememberedFolder]
    /// Optional so state written before an alternate destination existed still
    /// decodes. A missing key is the default, which is filing in place.
    public var storedDestination: DestinationSetting?
    /// Folders the user forgot whose grants are kept because History still
    /// names them. Optional for the same reason as `storedDestination`; read
    /// it through `retiredFolders`.
    public var storedRetiredFolders: [RememberedFolder]?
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

    /// Folders forgotten by the user whose grants are kept for undo alone.
    ///
    /// Forgetting a folder takes it off every list, out of every rule's scope,
    /// and stops its watch and reminder — but a tidy of it is still in History,
    /// and undo puts files back by resolving the folder's grant. Deleting the
    /// grant with the folder made every one of those tidies impossible to undo
    /// for good, while History went on offering Undo and the error advised
    /// opening the folder again: which minted a new identity History had never
    /// heard of. Spec 05 §2 keeps a tidy's grants until the tidy is cleared
    /// from History, and this is where they are kept.
    public var retiredFolders: [RememberedFolder] {
        get { storedRetiredFolders ?? [] }
        set { storedRetiredFolders = newValue.isEmpty ? nil : newValue }
    }

    /// A folder the app holds a grant for, whether it is still remembered or
    /// kept only for History's sake.
    ///
    /// For what undo and History reach for. Everything that offers folders to
    /// the user reads `folders`, which leaves the retired ones out.
    public func grantedFolder(id: FolderID) -> RememberedFolder? {
        folders.first { $0.id == id } ?? retiredFolders.first { $0.id == id }
    }

    /// The free tidies used so far.
    public var freeTidiesUsed: Set<UUID> {
        Set(storedFreeTidies ?? [])
    }

    /// Never lowered: a state file already written at a number is refused by
    /// any build that reads a lower one. 2 marks the kinds becoming rules in
    /// the list; 3 marks rules about an image's size, which a build before
    /// them cannot decode — refused by number, its settings file is left as it
    /// is, where a failed decode would have set it aside as damaged and started
    /// fresh. The number is read on its own before the rest of the file
    /// (`JSONDocumentStore.load(newestSchema:)`), which is what lets a file
    /// this build cannot decode be refused rather than taken for damage. With
    /// nothing released, no migration goes with either.
    public static let currentSchemaVersion = 3

    /// The state a machine that has never run this app starts from.
    ///
    /// The only difference from an empty one is the shipped rule list: the
    /// sixteen kinds, switched on, and the example rules, switched off. A blank
    /// rule list asks the user to invent a rule before they have seen one; an
    /// example that already did something would be the app making decisions
    /// nobody asked for. Disabled examples are neither.
    public static var firstRun: AppState {
        AppState(customRules: ShippedRules.all)
    }

    /// What an app with no usable state falls back to after its state file was
    /// found damaged: the sixteen kinds, so tidying still sorts by kind, and
    /// none of the examples — a user whose rules were destroyed should not
    /// also find examples they may have deleted long ago put back.
    public static var recoveredFromDamage: AppState {
        AppState(customRules: KindRules.editableRules)
    }

    public init(
        schemaVersion: Int = AppState.currentSchemaVersion,
        options: TidyOptions = .standard,
        exclusions: ExclusionPolicy = .standard,
        customRules: [TidyRule] = [],
        folders: [RememberedFolder] = [],
        destination: DestinationSetting = .inPlace
    ) {
        self.schemaVersion = schemaVersion
        self.options = options
        self.exclusions = exclusions
        self.customRules = customRules
        self.folders = folders
        self.storedDestination = destination == .inPlace ? nil : destination
    }

    /// Takes a folder the app no longer remembers out of every rule's scope.
    ///
    /// A rule given only to that folder is kept, on no folder, rather than
    /// deleted: the user wrote it, and forgetting a folder is not a decision
    /// about its rules. Left in, the id would name a folder nothing can reach —
    /// and if the same directory were remembered again under a new id, the old
    /// assignment would still be pointing at the stranger.
    mutating func forgettingFolderInRuleScopes(_ id: FolderID) {
        for index in customRules.indices {
            customRules[index].scope = customRules[index].scope.forgetting(id)
        }
    }

    /// Points every rule given to one of `folded` at `kept` instead: the same
    /// directory remembered twice, folded into one, keeps every rule either
    /// copy had.
    mutating func reassigningRuleScopes(from folded: Set<FolderID>, to kept: FolderID) {
        guard !folded.isEmpty else { return }
        for index in customRules.indices {
            guard case let .folders(chosen) = customRules[index].scope,
                  !chosen.isDisjoint(with: folded)
            else { continue }
            customRules[index].scope = .folders(chosen.subtracting(folded).union([kept]))
        }
    }

    /// Changes every destination that files into one of `ids`, the global one
    /// and each folder's own, to what `replacement` makes of it. Nil sends the
    /// global one back to filing in place, and a folder's own back to
    /// following the global setting.
    mutating func replaceDestinations(
        filingInto ids: Set<FolderID>,
        with replacement: (DestinationSetting) -> DestinationSetting?
    ) {
        if let id = destination.folderID, ids.contains(id) {
            destination = replacement(destination) ?? .inPlace
        }
        for index in folders.indices {
            guard let own = folders[index].profile.destination,
                  let id = own.folderID, ids.contains(id)
            else { continue }
            folders[index].profile.destination = replacement(own)
        }
    }

    public var ruleSet: RuleSet {
        ruleSet(forFolder: nil)
    }

    /// The rules that apply to one folder: the list, in its order, narrowed to
    /// the rules given to that folder — with the archive sweep ahead of all of
    /// them when the folder is swept rather than sorted.
    ///
    /// The one place a rule's scope is honoured, so the preview, the tidy, the
    /// watch and the reminder cannot each answer it differently. A folder the
    /// app does not remember (`nil`) gets only the rules for every folder.
    public func ruleSet(forFolder id: FolderID?) -> RuleSet {
        let profile = id.flatMap { folderID in
            folders.first { $0.id == folderID }?.profile
        } ?? .empty
        let applying = customRules.filter { $0.scope.includes(id) }

        return RuleSet(
            custom: profile.archivesInsteadOfSorting
                ? [KindRules.desktopArchive()] + applying
                : applying,
            // Nothing beyond the list: every kind the app knows is a rule in it.
            builtIn: []
        )
    }

    /// Every folder the app remembers, for a scope that has to name them.
    public var rememberedFolderIDs: Set<FolderID> {
        Set(folders.map(\.id))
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
    /// Every folder tidies file *into* is left out — the global destination
    /// and any one folder's own. Granting one goes through the same "remember"
    /// as opening a folder to tidy, which stamps it as just used — so without
    /// this it would take the first chip, ahead of every folder the user
    /// actually tidies, and offer to tidy the archive. Only the global one used
    /// to be left out, so picking a destination for one folder put that
    /// folder's archive first in the window and the menu bar. The grant is
    /// untouched: it is still listed under Folders, and dropping it still works.
    public var chipFolders: [RememberedFolder] {
        let destinations = destinationFolderIDs
        return Array(
            recentFolders
                .filter { !destinations.contains($0.id) }
                .prefix(AppStateStore.maximumRecentChips)
        )
    }

    /// Every folder some tidy files into: the global destination and each
    /// remembered folder's own.
    public var destinationFolderIDs: Set<FolderID> {
        Set([destination.folderID].compactMap(\.self) + folders.compactMap(\.profile.destination?.folderID))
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
    /// Tells listeners each time a change has been written.
    private nonisolated let announcer = ChangeAnnouncer()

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
            state = try store.load(newestSchema: AppState.currentSchemaVersion) ?? AppState.firstRun
        } catch let refusal as RecordStoreError {
            // Written by a newer build, or not readable just now. Neither is
            // damage: the file is left exactly as it is, with every grant, rule
            // and folder in it, and the app does not open over it.
            throw refusal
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
            // Older. Until 1.0 ships no state exists outside development, so an
            // older file is taken as it stands and re-saved at the current
            // number; one that no longer decodes goes down the damaged path, and
            // Restore Default Rules puts a list back. From 1.0 on, a version that
            // changes the shape gets its migration here, where the number it was
            // written with is still known.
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
    ///
    /// The transform may throw — a write that finds nothing to write to says
    /// so — and then nothing is saved.
    public func update(_ transform: @Sendable (inout AppState) throws -> Void) throws {
        var updated = state
        try transform(&updated)
        try store.save(updated)
        state = updated
        announcer.announce()
    }

    /// A signal for every change written, whichever part of the app wrote it.
    ///
    /// For a window showing settings: the preview's "Never Move This", the
    /// watch learning a file was moved back, a folder dropped on the window —
    /// all change what Settings shows, and none of them goes through it.
    public nonisolated func changes() -> AsyncStream<Void> {
        announcer.stream()
    }

    // MARK: Folders

    /// Remembers a folder the user just granted, refreshing it if already known.
    ///
    /// Known first by `identity`, the directory's own identity on its volume:
    /// a folder renamed or moved and then dropped again is the folder it was,
    /// with its rules, watch and history, not a stranger at a new path. Matched
    /// by path where there is no identity to go on.
    @discardableResult
    public func remember(
        url: URL,
        bookmark: Data,
        identity: String? = nil,
        now: Date
    ) throws -> RememberedFolder {
        let path = url.standardizedFileURL.path
        let folder: RememberedFolder

        // By path, matched the way the volume matches. The default macOS format
        // is case-insensitive, so opening "~/downloads" after "~/Downloads" made
        // a second remembered folder for one directory — its own id, its own
        // profile, its own watch, and two rows in the Folders tab. Never a
        // folder whose identity says it is another directory: its path is only
        // where it was last seen, and it may since have moved on.
        let match = identity.flatMap { identity in state.folders.first { $0.identity == identity } }
            ?? state.folders.first { Self.isSameFolder($0, path: path, identity: identity) }
        // A folder forgotten earlier and handed over again is the folder it
        // was to History: it comes back under the id History knows it by, so
        // its tidies can be undone again — with nothing else of what it had,
        // since forgetting it was the user deciding about its settings, and
        // its profile was not kept.
        let retired = match == nil
            ? identity.flatMap { identity in state.retiredFolders.first { $0.identity == identity } }
                ?? state.retiredFolders.first { Self.isSameFolder($0, path: path, identity: identity) }
            : nil
        if var existing = match ?? retired {
            existing.bookmark = bookmark
            existing.lastUsedAt = now
            existing.hasLostAccess = false
            // Where it is now, and what it is called now: found by identity, it
            // may have been renamed since it was last seen.
            existing.lastKnownPath = path
            existing.displayName = url.lastPathComponent
            existing.identity = identity ?? existing.identity
            folder = existing
        } else {
            folder = RememberedFolder(
                bookmark: bookmark,
                lastKnownPath: path,
                displayName: url.lastPathComponent,
                lastUsedAt: now,
                identity: identity
            )
        }

        try update { state in
            // Anything else remembered here is this directory remembered twice,
            // and folds into it. What it held is carried over rather than lost:
            // its profile when this one has none, and every destination that
            // filed into it, which would otherwise name a folder that is gone.
            let duplicates = state.folders.filter {
                $0.id != folder.id && Self.isSameFolder($0, path: path, identity: identity)
            }
            var kept = folder
            if kept.profile.isEmpty, let profile = duplicates.first(where: { !$0.profile.isEmpty })?.profile {
                kept.profile = profile
            }
            let folded = Set(duplicates.map(\.id))
            state.folders.removeAll { $0.id == kept.id || folded.contains($0.id) }
            state.retiredFolders.removeAll { $0.id == kept.id }
            state.folders.append(kept)
            state.replaceDestinations(filingInto: folded) { .folder(id: kept.id, isDated: $0.isDated) }
            state.reassigningRuleScopes(from: folded, to: kept.id)
        }
        return state.folders.first { $0.id == folder.id } ?? folder
    }

    /// Whether a remembered folder is the directory at `path`, whose identity
    /// on its volume is `identity`.
    ///
    /// Paths compare case-insensitively, like the volume.
    /// `ProtectedLocationPolicy` and `DestinationInventory` both fold case for
    /// the same reason and say so. Two known identities that differ are two
    /// directories, whatever their paths say.
    private static func isSameFolder(_ folder: RememberedFolder, path: String, identity: String?) -> Bool {
        guard folder.lastKnownPath.compare(path, options: .caseInsensitive) == .orderedSame else {
            return false
        }
        guard let identity, let known = folder.identity else { return true }
        return identity == known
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

    /// Forgets a folder: off every list, out of every rule's scope, its watch
    /// and reminder gone with its profile.
    ///
    /// Its grant is kept, apart, for as long as History may need it to undo a
    /// tidy of the folder — `pruneRetiredFolders(keeping:)` lets it go once
    /// nothing there names it.
    public func forgetFolder(id: FolderID) throws {
        try update { state in
            if let forgotten = state.folders.first(where: { $0.id == id }) {
                state.retiredFolders.removeAll { $0.id == id }
                state.retiredFolders.append(
                    RememberedFolder(
                        id: forgotten.id,
                        bookmark: forgotten.bookmark,
                        lastKnownPath: forgotten.lastKnownPath,
                        displayName: forgotten.displayName,
                        lastUsedAt: forgotten.lastUsedAt,
                        hasLostAccess: forgotten.hasLostAccess,
                        identity: forgotten.identity
                    )
                )
            }
            state.folders.removeAll { $0.id == id }
            // A destination the app no longer has a grant for is not a
            // destination. Left set, every later tidy would fail to resolve it
            // and the user would be told their folder is unreachable rather than
            // that they forgot the folder they were filing into. A folder's own
            // goes back to following the global setting.
            state.replaceDestinations(filingInto: [id]) { _ in nil }
            state.forgettingFolderInRuleScopes(id)
        }
    }

    /// Lets go of the grants kept for History that it no longer needs: every
    /// retired folder no tidy in `referenced` names.
    ///
    /// Called with the folders the history still names — after History is
    /// cleared, with none — so a forgotten folder's grant lasts exactly as
    /// long as an undo could want it.
    public func pruneRetiredFolders(keeping referenced: Set<FolderID>) throws {
        guard state.retiredFolders.contains(where: { !referenced.contains($0.id) }) else { return }
        try update { state in
            state.retiredFolders.removeAll { !referenced.contains($0.id) }
        }
    }

    /// Records that a grant no longer resolves, so the UI can offer to re-open
    /// the folder instead of failing silently.
    public func markAccessLost(id: FolderID) throws {
        try update { state in
            if let index = state.folders.firstIndex(where: { $0.id == id }) {
                state.folders[index].hasLostAccess = true
            } else if let index = state.retiredFolders.firstIndex(where: { $0.id == id }) {
                state.retiredFolders[index].hasLostAccess = true
            }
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

    /// The grant of a remembered folder, or of a forgotten one History still
    /// needs, so undo can reach either.
    public func bookmark(for id: FolderID) async -> Data? {
        state.grantedFolder(id: id)?.bookmark
    }

    public func setBookmark(_ data: Data, for id: FolderID) async throws {
        try update { state in
            if let index = state.folders.firstIndex(where: { $0.id == id }) {
                state.folders[index].bookmark = data
            } else if let index = state.retiredFolders.firstIndex(where: { $0.id == id }) {
                state.retiredFolders[index].bookmark = data
            }
        }
    }

    /// Clears the unreachable flag and keeps the remembered path in step with
    /// where the folder now is — a rename otherwise leaves the old name in the
    /// chips and in every record written afterwards.
    ///
    /// Writes nothing when neither has changed: this is said after every
    /// resolve, and a save per preview would be a file rewritten for no reason.
    public func markResolved(id: FolderID, at path: String) throws {
        guard let folder = state.grantedFolder(id: id) else { return }
        let hasMoved = !path.isEmpty && folder.lastKnownPath != path
        guard folder.hasLostAccess || hasMoved else { return }

        try update { state in
            func resolved(_ folder: inout RememberedFolder) {
                folder.hasLostAccess = false
                guard hasMoved else { return }
                folder.lastKnownPath = path
                folder.displayName = URL(fileURLWithPath: path).lastPathComponent
            }
            if let index = state.folders.firstIndex(where: { $0.id == id }) {
                resolved(&state.folders[index])
            } else if let index = state.retiredFolders.firstIndex(where: { $0.id == id }) {
                resolved(&state.retiredFolders[index])
            }
        }
    }
}
