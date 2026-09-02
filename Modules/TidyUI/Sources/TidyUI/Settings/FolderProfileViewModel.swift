internal import Foundation
public import Observation
public import TidyDomain

/// Edits what one folder does differently from the global rules.
@MainActor
@Observable
public final class FolderProfileViewModel: Identifiable {
    public let id: FolderID
    public let displayName: String
    public private(set) var rules: [TidyRule] = []
    public private(set) var watchPolicy: WatchPolicy
    public private(set) var message: String?

    private let store: any SettingsStoring
    private let onChange: @MainActor () async -> Void

    public init(
        folder: FolderSummary,
        store: any SettingsStoring,
        onChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.id = folder.id
        self.displayName = folder.displayName
        self.watchPolicy = folder.watchPolicy
        self.store = store
        self.onChange = onChange
    }

    public var usesGlobalRulesOnly: Bool {
        rules.isEmpty
    }

    public var summary: String {
        rules.isEmpty
            ? "\(displayName) uses the global rules."
            : "\(displayName) adds \(rules.count == 1 ? "1 rule" : "\(rules.count) rules") of its own, which take priority."
    }

    public func load() async {
        rules = await store.folderRules(for: id)
    }

    public func makeRuleEditor() -> RuleEditorViewModel {
        RuleEditorViewModel(
            store: store,
            folderID: id,
            folderName: displayName
        ) { [weak self] in
            await self?.load()
            await self?.onChange()
        }
    }

    /// Turning watching on is the moment the app starts looking at a folder by
    /// itself, so it is opt-in per folder and never implied by anything else.
    public func setWatching(_ isEnabled: Bool) async {
        var policy = watchPolicy
        policy.isEnabled = isEnabled
        await applyWatchPolicy(policy)
    }

    public func setGracePeriod(seconds: Int) async {
        var policy = watchPolicy
        policy.gracePeriodSeconds = seconds
        await applyWatchPolicy(policy)
    }

    public func forgetException(_ relativePath: String) async {
        var policy = watchPolicy
        policy.forgetException(relativePath)
        await applyWatchPolicy(policy)
    }

    private func applyWatchPolicy(_ policy: WatchPolicy) async {
        let previous = watchPolicy
        watchPolicy = policy
        do {
            try await store.setWatchPolicy(policy, for: id)
            message = nil
        } catch {
            watchPolicy = previous
            message = error.localizedDescription
        }
        await onChange()
    }

    public func deleteRule(_ ruleID: RuleID) async {
        do {
            try await store.deleteFolderRule(ruleID, from: id)
            message = nil
        } catch {
            message = error.localizedDescription
        }
        await load()
        await onChange()
    }
}
