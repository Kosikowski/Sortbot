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

    // MARK: Categories

    public func setCategoryEnabled(_ isEnabled: Bool, id: RuleID) async {
        guard let index = snapshot.categories.firstIndex(where: { $0.id == id }) else { return }
        snapshot.categories[index].isEnabled = isEnabled
        let setting = snapshot.categories[index]
        await perform { try await self.store.setCategory(setting) }
    }

    public func setCategoryDestination(_ destination: String, id: RuleID) async {
        guard let index = snapshot.categories.firstIndex(where: { $0.id == id }) else { return }

        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty destination would silently move files to the folder root.
        guard !trimmed.isEmpty else {
            warning = localised("A built-in rule needs a folder name.")
            return
        }
        // Editable here as well as in the rule editor, so it needs the same
        // guard: a folder that steps outside the tidied folder can never be
        // honoured, and the preview must not promise one.
        guard let sanitised = RelativePath.sanitisedDirectory(trimmed) else {
            warning = localised("A folder name can't step outside the folder being tidied.")
            return
        }
        snapshot.categories[index].destinationSubpath = sanitised
        let setting = snapshot.categories[index]
        await perform { try await self.store.setCategory(setting) }
    }

    /// The folder a category stores right now.
    ///
    /// A rejected edit leaves the stored value untouched, so the field that was
    /// typed into has nothing to observe changing; it reads the truth back from
    /// here instead of going on showing what was refused.
    public func destination(forCategory id: RuleID) -> String? {
        snapshot.categories.first { $0.id == id }?.destinationSubpath
    }

    /// The user's global rules that file into this folder, other than through
    /// the built-in rule being changed — the ones a person changing that
    /// folder most likely meant to take along.
    ///
    /// Compared without regard to case, like the volume the folders are on:
    /// "pdfs" and "PDFs" are one folder there.
    public func rulesSharingFolder(_ folder: String) -> [TidyRule] {
        snapshot.customRules.filter {
            $0.destinationSubpath.compare(folder, options: .caseInsensitive) == .orderedSame
        }
    }

    /// Points these rules at another folder, leaving everything else about
    /// them — and their place in the order — as it was.
    public func moveRules(_ ids: [RuleID], toFolder folder: String) async {
        guard let sanitised = RelativePath.sanitisedDirectory(folder) else { return }
        for id in ids {
            guard let index = snapshot.customRules.firstIndex(where: { $0.id == id }) else { continue }
            var rule = snapshot.customRules[index]
            // A name that was only ever the folder echoed back follows it.
            if rule.name == rule.destinationSubpath { rule.name = sanitised }
            rule.destinationSubpath = sanitised
            snapshot.customRules[index] = rule
            let updated = rule
            await perform { try await self.store.updateCustomRule(updated) }
        }
    }

    /// Every folder a rule already files into, for the editor to offer — so
    /// pointing a second rule at "PDFs" is picking it, not retyping it.
    public var knownFolders: [String] {
        let folders = snapshot.categories.map(\.destinationSubpath)
            + snapshot.customRules.map(\.destinationSubpath)
        var seen: Set<String> = []
        return folders
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: The rule list

    /// One row of the Rules tab: one of the user's rules, or the block of
    /// built-in rules they sit either side of.
    public enum RuleListRow: Identifiable, Hashable, Sendable {
        case rule(TidyRule)
        case builtIns

        public var id: String {
            switch self {
            case let .rule(rule): rule.id.rawValue
            case .builtIns: "builtins"
            }
        }
    }

    /// The whole list in the order files are checked.
    public var ruleRows: [RuleListRow] {
        let before = snapshot.customRules.filter { $0.placement == .beforeBuiltIns }
        let after = snapshot.customRules.filter { $0.placement == .afterBuiltIns }
        return before.map(RuleListRow.rule) + [.builtIns] + after.map(RuleListRow.rule)
    }

    /// A drag in the list. The built-in block moves as one row, so dragging a
    /// rule across it — or it across rules — is what changes which side a
    /// rule is on.
    public func moveRuleRows(fromOffsets source: IndexSet, toOffset destination: Int) async {
        var rows = ruleRows
        rows.move(fromOffsets: source, toOffset: destination)
        guard let block = rows.firstIndex(of: .builtIns) else { return }

        func rules(_ slice: ArraySlice<RuleListRow>, _ placement: RulePlacement) -> [TidyRule] {
            slice.compactMap { row in
                guard case var .rule(rule) = row else { return nil }
                rule.placement = placement
                return rule
            }
        }
        let before = rules(rows[..<block], .beforeBuiltIns)
        let after = rules(rows[(block + 1)...], .afterBuiltIns)
        snapshot.customRules = before + after

        let beforeIDs = before.map(\.id)
        let afterIDs = after.map(\.id)
        await perform { try await self.store.arrangeCustomRules(before: beforeIDs, after: afterIDs) }
    }

    /// Hands the editor the same store, and reloads once a rule is added so the
    /// list reflects it immediately.
    public func makeRuleEditor() -> RuleEditorViewModel {
        RuleEditorViewModel(store: store, suggester: suggester, knownFolders: knownFolders) { [weak self] in
            await self?.reload()
        }
    }

    /// An editor opened on an existing rule, or `nil` when the sentence builder
    /// cannot hold that rule exactly.
    ///
    /// Nil is a real answer and the row acts on it: a rule using a glob, a
    /// nested condition or a dated destination has no Edit button at all,
    /// because an editor that cannot represent it cannot write it back
    /// unchanged.
    public func makeRuleEditor(editing rule: TidyRule) -> RuleEditorViewModel? {
        RuleEditorViewModel(
            editing: rule,
            store: store,
            suggester: suggester,
            knownFolders: knownFolders
        ) { [weak self] in
            await self?.reload()
        }
    }

    public func makeProfileEditor(for folder: FolderSummary) -> FolderProfileViewModel {
        FolderProfileViewModel(
            folder: folder,
            store: store,
            suggester: suggester
        ) { [weak self] in
            await self?.reload()
        }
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
        // Forgetting the folder tidies file *into* resets that setting in the
        // store, and the General tab would go on naming a folder the app no
        // longer has. Reloaded rather than guessed at, for the same reason
        // choosing a destination is.
        let wasDestination = snapshot.destination.folderID == id
        snapshot.folders.removeAll { $0.id == id }
        await perform { try await self.store.forgetFolder(id: id) }
        if wasDestination {
            await reload()
        }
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
