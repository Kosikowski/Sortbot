public import Foundation
public import Observation
public import TidyDomain
public import TidyIntelligence

@MainActor
@Observable
public final class SettingsViewModel {
    public private(set) var snapshot: SettingsSnapshot
    /// Set when the system disagreed with the user's request — most often a
    /// login item that could not be registered. Never silently swallowed.
    public private(set) var warning: String?

    private let store: any SettingsStoring
    private let suggester: (any RuleSuggesting)?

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

    // MARK: General

    public func setIncludesSubfolders(_ value: Bool) async {
        await updateOptions { $0.includesSubfolders = value }
    }

    public func setRemovesEmptiedFolders(_ value: Bool) async {
        await updateOptions { $0.removesEmptiedFolders = value }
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
            warning = localised("A category needs a folder name.")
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

    public func moveCategories(fromOffsets source: IndexSet, toOffset destination: Int) async {
        snapshot.categories.move(fromOffsets: source, toOffset: destination)
        let order = snapshot.categories.map(\.id)
        await perform { try await self.store.setCategoryOrder(order) }
    }

    /// Hands the editor the same store, and reloads once a rule is added so the
    /// list reflects it immediately.
    public func makeRuleEditor() -> RuleEditorViewModel {
        RuleEditorViewModel(store: store, suggester: suggester) { [weak self] in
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

    public func addIgnoredPath(_ path: String) async {
        // An empty entry would match every candidate, quietly turning every
        // future tidy into a no-op.
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await updateExclusions { $0.ignoredRelativePaths.insert(trimmed) }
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
    }

    public func dismissWarning() {
        warning = nil
    }

    private func perform(_ operation: @Sendable () async throws -> Void) async {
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
}
