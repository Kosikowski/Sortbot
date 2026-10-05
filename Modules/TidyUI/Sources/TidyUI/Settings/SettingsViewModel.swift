public import Foundation
public import TidyApplication
public import Observation
public import TidyDomain

@MainActor
@Observable
public final class SettingsViewModel {
    public private(set) var snapshot: SettingsSnapshot
    /// Set when the system disagreed with the user's request — most often a
    /// login item that could not be registered. Never silently swallowed.
    public private(set) var warning: String?

    private let store: any SettingsStoring
    private let suggester: (any RuleSuggesting)?

    /// The last write asked for, so the next one queues behind it.
    ///
    /// Every mutator here is fired from a SwiftUI binding and forgotten, and two
    /// rapid changes to one setting enter the store in whatever order their
    /// tasks happen to be scheduled — so the value the user set *first* could be
    /// the one that landed last and stayed.
    @ObservationIgnored private var lastWrite: Task<Void, Never>?

    public init(
        store: any SettingsStoring,
        snapshot: SettingsSnapshot,
        suggester: (any RuleSuggesting)? = nil
    ) {
        self.store = store
        self.snapshot = snapshot
        self.suggester = suggester
    }

    public func reload() async {
        snapshot = await store.snapshot()
    }

    /// Unlocked, free tidies left, or neither, as last asked. Nil until then.
    public private(set) var tidyAccess: TidyAccess?

    public func refreshTidyAccess() async {
        tidyAccess = await store.tidyAccess()
    }

    // MARK: General

    public func setIncludesSubfolders(_ value: Bool) async {
        await updateOptions { $0.includesSubfolders = value }
    }

    public func setRemovesEmptiedFolders(_ value: Bool) async {
        await updateOptions { $0.removesEmptiedFolders = value }
    }

    /// Whether loose folders are sorted like files.
    ///
    /// Off by default, and the planner has honoured it since it was written —
    /// but nothing could set it, so the option existed only in the type.
    public func setMovesFolders(_ value: Bool) async {
        await updateOptions { $0.movesFolders = value }
    }

    public func setConflictResolution(_ value: ConflictResolution) async {
        await updateOptions { $0.defaultConflictResolution = value }
    }

    public func setDatalessPolicy(_ value: DatalessPolicy) async {
        await updateOptions { $0.datalessPolicy = value }
    }

    private func updateOptions(_ transform: (inout TidyOptions) -> Void) async {
        var options = snapshot.options
        transform(&options)
        snapshot.options = options
        let updated = options
        await perform { try await self.store.setOptions(updated) }
    }

    // MARK: Launch at login

    public func setLaunchAtLogin(_ isEnabled: Bool) async {
        do {
            let achieved = try await store.setLaunchAtLogin(isEnabled)
            snapshot.loginItem = achieved
            // Prefer the specific remediation ("approve it in System Settings")
            // over a generic complaint; silence when nothing is required.
            warning = achieved.remediation
                ?? (achieved.isOn == isEnabled
                    ? nil
                    : localised("macOS did not apply that change."))
        } catch {
            // Reflect what is actually true rather than leaving the switch lying.
            snapshot.loginItem = await store.snapshot().loginItem
            warning = localised(
                "Could not change the login item: \(FailureMessage.text(for: error))"
            )
        }
    }

    // MARK: The rule list

    /// Every folder a rule already files into, for the editor to offer — so
    /// pointing a second rule at "PDFs" is picking it, not retyping it.
    public var knownFolders: [String] {
        RuleEditorViewModel.knownFolders(in: snapshot.customRules.map(\.destinationSubpath))
    }

    /// Hands the editor the same store, and reloads once a rule is added so the
    /// list reflects it immediately. A rule added here is for every folder
    /// until it is narrowed.
    public func makeRuleEditor() -> RuleEditorViewModel {
        RuleEditorViewModel(
            store: store,
            suggester: suggester,
            folders: snapshot.folders,
            knownFolders: knownFolders
        ) { [weak self] in
            await self?.reload()
        }
    }

    /// An editor opened on an existing rule, or `nil` when the sentence builder
    /// cannot hold that rule exactly.
    ///
    /// Given the rest of the list, so that moving this rule's folder can offer
    /// to take along the rules that share it.
    public func makeRuleEditor(editing rule: TidyRule) -> RuleEditorViewModel? {
        RuleEditorViewModel(
            editing: rule,
            store: store,
            suggester: suggester,
            folders: snapshot.folders,
            knownFolders: knownFolders,
            neighbours: snapshot.customRules
        ) { [weak self] in
            await self?.reload()
        }
    }

    /// Which folders a rule in the list applies to, as its row says it.
    public func scopeSummary(for rule: TidyRule) -> String {
        ScopeWording.short(rule.scope, among: snapshot.folders)
    }

    /// What deleting a rule takes away, said before it is deleted: one rule,
    /// so every folder it applies to loses it at once.
    public func deletionMessage(for rule: TidyRule) -> String {
        let names = ScopeWording.folderNames(in: rule.scope, among: snapshot.folders)
        switch rule.scope {
        case .allFolders:
            return localised("It is used by every folder you tidy, and goes from all of them.")
        case .folders where names.isEmpty:
            return localised("No folder uses it.")
        case .folders:
            let folderList = ScopeWording.list(names)
            return localised("It goes from \(folderList).")
        }
    }

    /// How many rules switched on apply to one folder, out of all those
    /// switched on — for the Folders tab to say beside it.
    public func ruleSummary(for folder: FolderSummary) -> String {
        if folder.archivesInsteadOfSorting {
            return localised("Swept into dated folders")
        }
        let use = RuleUse.counting(list: snapshot.customRules, folder: folder.id, sweeps: false)
        guard use.differs else { return localised("uses every rule") }
        let applied = use.applied
        let listed = use.listed
        return localised("Rules used: \(applied) of \(listed)")
    }

    /// - Parameter rule: a rule to open once the folder's settings are shown,
    ///   asked for from its plan.
    public func makeProfileEditor(for folder: FolderSummary, opening rule: RuleID? = nil) -> FolderProfileViewModel {
        FolderProfileViewModel(
            folder: folder,
            store: store,
            suggester: suggester,
            opening: rule
        ) { [weak self] in
            await self?.reload()
        }
    }

    /// Where a rule asked for from a folder's plan is changed, so that the
    /// change reaches that plan.
    public enum RuleOpening: Equatable, Sendable {
        /// In the editor, here: the rule, which is the same rule in every
        /// folder it applies to.
        case editor(TidyRule)
        /// In the folder's settings: the archive sweep, which is not a rule in
        /// the list but a switch on the folder.
        case inFolder(FolderID)
        /// Nowhere. `ruleNotice` says why.
        case unavailable
    }

    /// Said above the rule list when a rule asked for from a plan cannot be
    /// opened, rather than nothing happening at all.
    public private(set) var ruleNotice: String?

    public func dismissRuleNotice() {
        ruleNotice = nil
    }

    public func opening(rule id: RuleID, from folder: FolderID?) async -> RuleOpening {
        ruleNotice = nil
        if let folder, id == KindRules.desktopArchive().id {
            return .inFolder(folder)
        }
        await reload()
        guard let rule = snapshot.customRules.first(where: { $0.id == id }) else {
            ruleNotice = localised("That rule is no longer in the list.")
            return .unavailable
        }
        guard RuleRoundTrip.editableForm(for: rule) != nil else {
            ruleNotice = localised(
                "“\(rule.name)” does more than the sentence builder can show, so it can't be edited here. Delete it and write a new one to change it."
            )
            return .unavailable
        }
        return .editor(rule)
    }

    /// Reorders the list, which is what decides priority between two rules
    /// that could both claim a file — a .psd fits Design and Images, and goes
    /// to whichever is higher.
    public func moveCustomRules(fromOffsets source: IndexSet, toOffset destination: Int) async {
        snapshot.customRules.move(fromOffsets: source, toOffset: destination)
        let order = snapshot.customRules.map(\.id)
        await perform { try await self.store.setCustomRuleOrder(order) }
    }

    public func deleteCustomRule(id: RuleID) async {
        snapshot.customRules.removeAll { $0.id == id }
        await perform { try await self.store.deleteCustomRule(id: id) }
    }

    /// Switches one of the user's own rules on or off — how an example rule is
    /// taken up, since they all ship off.
    public func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async {
        guard let index = snapshot.customRules.firstIndex(where: { $0.id == id }) else { return }
        snapshot.customRules[index].isEnabled = isEnabled
        await perform { try await self.store.setCustomRuleEnabled(isEnabled, id: id) }
    }

    /// Everything on the Rules tab back as it was on a first run. Reloaded
    /// rather than rebuilt here, so what the list shows is what the store kept.
    public func resetRulesToShipped() async {
        await perform { try await self.store.resetRulesToShipped() }
        await reload()
    }

    // MARK: Where tidied files go

    /// The wrapper folder today's tidy would use, asked of the setting itself.
    ///
    /// Computed for the same reason the archive sweep's example is: a date
    /// spelled out in the catalog is right for one day and quietly wrong for
    /// every one after it.
    public static func datedFolderExample(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        DestinationSetting.folder(id: FolderID(), isDated: true)
            .wrapperDirectory(on: now, calendar: calendar)
    }

    public func setDestinationInPlace() async {
        snapshot.destination = .inPlace
        snapshot.destinationFolder = nil
        await perform { try await self.store.setDestinationInPlace() }
        // Reloaded rather than guessed at: the store is the one that knows which
        // folder id the grant ended up under.
        await reload()
    }

    public func setDestinationFolder(at url: URL) async {
        await perform { try await self.store.setDestinationFolder(at: url) }
        await reload()
    }

    public func setDestinationIsDated(_ isDated: Bool) async {
        snapshot.destination = snapshot.destination.settingDated(isDated)
        await perform { try await self.store.setDestinationIsDated(isDated) }
    }

    // MARK: Exclusions

    public func setSkipsHiddenFiles(_ value: Bool) async {
        await updateExclusions { $0.skipsHiddenFiles = value }
    }

    public func setSkipsSymbolicLinks(_ value: Bool) async {
        await updateExclusions { $0.skipsSymbolicLinks = value }
    }

    public func setPinnedTag(_ tag: String) async {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        await updateExclusions { $0.pinnedTag = trimmed.isEmpty ? nil : trimmed }
    }

    public func addIgnoredPattern(_ pattern: String) async {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !snapshot.exclusions.ignoredNameGlobs.contains(trimmed) else { return }
        await updateExclusions { $0.ignoredNameGlobs.append(trimmed) }
    }

    public func removeIgnoredPattern(_ pattern: String) async {
        await updateExclusions { $0.ignoredNameGlobs.removeAll { $0 == pattern } }
    }

    /// The ignore list, in the order a person reading it would expect.
    ///
    /// `<` on `String` compares scalar values, which files accented names after
    /// "Z" and "Item 10" before "Item 2". `localizedStandardCompare` is what the
    /// Finder uses.
    public var ignoredPaths: [String] {
        snapshot.exclusions.ignoredRelativePaths.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    public func addIgnoredPath(_ path: String) async {
        // An empty entry would match every candidate, quietly turning every
        // future tidy into a no-op.
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await updateExclusions { $0.ignoredRelativePaths.insert(trimmed) }
    }

    /// Adds a file or folder the user dropped in, or picked from a panel.
    ///
    /// The ignore list is written in paths relative to whatever folder is being
    /// tidied, and a dropped URL is absolute — so it is measured against the
    /// folders the app already knows. Anything outside all of them is kept by
    /// name, which is what its relative path would be if it sat at the top of a
    /// folder the user later tidies.
    public func addIgnoredFile(at url: URL) async {
        await addIgnoredPath(Self.ignorePath(for: url, in: snapshot.folders))
    }

    static func ignorePath(for url: URL, in folders: [FolderSummary]) -> String {
        let path = url.standardizedFileURL.path
        let relatives = folders.compactMap { folder -> String? in
            let root = URL(fileURLWithPath: folder.path).standardizedFileURL.path
            guard path.hasPrefix(root + "/") else { return nil }
            return String(path.dropFirst(root.count + 1))
        }
        // The deepest root wins. A remembered folder inside another remembered
        // folder gives the shorter path, and the shorter path is the one that
        // describes the file where the user actually sees it.
        return relatives.min { $0.count < $1.count } ?? url.lastPathComponent
    }

    public func removeIgnoredPath(_ path: String) async {
        await updateExclusions { $0.ignoredRelativePaths.remove(path) }
    }

    private func updateExclusions(_ transform: (inout ExclusionPolicy) -> Void) async {
        var exclusions = snapshot.exclusions
        transform(&exclusions)
        snapshot.exclusions = exclusions
        let updated = exclusions
        await perform { try await self.store.setExclusions(updated) }
    }

    // MARK: Folders

    public func forgetFolder(id: FolderID) async {
        snapshot.folders.removeAll { $0.id == id }
        await perform { try await self.store.forgetFolder(id: id) }
        // Reloaded whatever the folder was: rules given to it no longer are,
        // and a row still naming it would name a folder the app has let go —
        // as would the General tab, were it the folder tidies file into.
        await reload()
    }

    public func dismissWarning() {
        warning = nil
    }

    private func perform(_ operation: @escaping @Sendable () async throws -> Void) async {
        let previous = lastWrite
        let write = Task { @MainActor in
            _ = await previous?.value
            do {
                try await operation()
                warning = nil
            } catch {
                warning = localised(
                    "That change could not be saved: \(FailureMessage.text(for: error))"
                )
                await reload()
            }
        }
        lastWrite = write
        await write.value
    }
}
