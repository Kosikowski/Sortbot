import Foundation
import TidyApplication
import TidyDomain
import TidyFileSystem
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI

/// Adapts the persisted app state and the login item to what the settings
/// window asks for.
struct AppSettingsStore: SettingsStoring {
    private let state: AppStateStore
    private let loginItem: LoginItemService
    private let reminders: ReminderScheduler
    /// The same policy the coordinator refuses folders with.
    ///
    /// Applied when a destination is *chosen* as well as when one is used: the
    /// preview refuses a protected destination, but it refuses it as though the
    /// folder being tidied were the problem, two tabs away from the setting
    /// that actually is. Refusing at the panel says which.
    private let protectedLocations: ProtectedLocationPolicy
    private let accessGate: any TidyAccessGating
    /// The same minting the window's own folders go through, so a destination
    /// picked in settings is balanced exactly as a folder opened to tidy is.
    private let bookmarks: any BookmarkMaking
    private let onSchedulesChanged: @Sendable () async -> Void
    private let onWatchedConfigurationChanged: @Sendable () async -> Void

    init(
        state: AppStateStore,
        loginItem: LoginItemService,
        reminders: ReminderScheduler,
        protectedLocations: ProtectedLocationPolicy,
        accessGate: any TidyAccessGating,
        bookmarks: any BookmarkMaking = SecurityScopedBookmarks(),
        onSchedulesChanged: @escaping @Sendable () async -> Void = {},
        onWatchedConfigurationChanged: @escaping @Sendable () async -> Void = {}
    ) {
        self.state = state
        self.loginItem = loginItem
        self.reminders = reminders
        self.protectedLocations = protectedLocations
        self.accessGate = accessGate
        self.bookmarks = bookmarks
        self.onSchedulesChanged = onSchedulesChanged
        self.onWatchedConfigurationChanged = onWatchedConfigurationChanged
    }

    /// Makes a change, and then tells the watch service to re-read without
    /// waiting for it to finish.
    ///
    /// Every mutator below whose result a watched folder is counted by goes
    /// through here. Written as one funnel rather than a call at the end of each
    /// method because the bug this fixes was precisely an omission: watching ran
    /// on launch-time settings, and nothing in a new mutator would have said so.
    ///
    /// The re-read is *not* awaited, and that is the point. It re-scans and
    /// re-plans every watched folder, which on a large one is seconds — and
    /// `SettingsViewModel` queues each write behind the last, so awaiting it put
    /// an unbounded wait between two ticks of a checkbox. Worse, the wait
    /// outlived the app: quit is held for tidies, not for settings, so a write
    /// still queued behind a re-scan was lost after the switch had already shown
    /// it applied. Returning once the change is *on disk* closes that window;
    /// the counts are allowed to arrive late, and `refresh` already discards an
    /// answer that lands out of order.
    private func changingWhatWatchingReads(
        _ mutate: () async throws -> Void
    ) async throws {
        try await mutate()
        let notify = onWatchedConfigurationChanged
        Task { await notify() }
    }

    func tidyAccess() async -> TidyAccess {
        await accessGate.access()
    }

    func snapshot() async -> SettingsSnapshot {
        let current = await state.currentState()
        return SettingsSnapshot(
            options: current.options,
            exclusions: current.exclusions,
            customRules: current.customRules,
            folders: current.recentFolders.map {
                FolderSummary(
                    id: $0.id,
                    displayName: $0.displayName,
                    path: $0.lastKnownPath,
                    hasLostAccess: $0.hasLostAccess,
                    ownRuleCount: $0.profile.customRules.count,
                    ownRuleOverrideCount: $0.profile.ruleOverrides.count,
                    watchPolicy: $0.profile.watchPolicy,
                    schedule: $0.profile.schedule
                )
            },
            // The system's answer, not a remembered preference: the user can
            // revoke the login item in System Settings without telling the app.
            loginItem: await Self.presentation(of: loginItem),
            destination: current.destination,
            // Resolved here rather than in the view: the setting holds an id,
            // and a path is the only part of it a person recognises.
            destinationFolder: current.destination.folderID.flatMap { id in
                current.folders.first { $0.id == id }.map {
                    FolderSummary(
                        id: $0.id,
                        displayName: $0.displayName,
                        path: $0.lastKnownPath,
                        hasLostAccess: $0.hasLostAccess
                    )
                }
            }
        )
    }

    func setOptions(_ options: TidyOptions) async throws {
        try await changingWhatWatchingReads {
            try await state.update { $0.options = options }
        }
    }

    func setExclusions(_ exclusions: ExclusionPolicy) async throws {
        try await changingWhatWatchingReads {
            try await state.update { $0.exclusions = exclusions }
        }
    }

    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        try await changingWhatWatchingReads {
            try await state.update { $0.customRules.place(rule, placement) }
        }
    }

    /// Reorders the list. Written as an explicit order rather than a move, so a
    /// list the window has since reloaded cannot apply an offset to the wrong
    /// rule.
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                let position = Dictionary(
                    ids.enumerated().map { ($1, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                // Anything the window did not know about keeps its place at the
                // end rather than vanishing: the order arrives from a snapshot,
                // and a rule added since is not in it.
                state.customRules = state.customRules.enumerated().sorted { left, right in
                    let leftPosition = position[left.element.id] ?? (ids.count + left.offset)
                    let rightPosition = position[right.element.id] ?? (ids.count + right.offset)
                    return leftPosition < rightPosition
                }
                .map(\.element)
            }
        }
    }

    /// Replaces a rule in place, so editing one does not move it.
    ///
    /// A rule that is no longer there is not put back: the only way that happens
    /// is the rule being deleted from another window while the editor was open,
    /// and re-adding it would resurrect something the user has just discarded.
    func updateCustomRule(_ rule: TidyRule) async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                guard let index = state.customRules.firstIndex(where: { $0.id == rule.id })
                else { return }
                state.customRules[index] = rule
            }
        }
    }

    func deleteCustomRule(id: RuleID) async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                state.customRules.removeAll { $0.id == id }
                state.forgettingChangesToMissingRules()
            }
        }
    }

    func resetRulesToShipped() async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                state.customRules = AppState.firstRun.customRules
                state.forgettingChangesToMissingRules()
            }
        }
    }

    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                guard let index = state.customRules.firstIndex(where: { $0.id == id }) else {
                    return
                }
                state.customRules[index].isEnabled = isEnabled
            }
        }
    }

    func setDestinationInPlace() async throws {
        try await changingWhatWatchingReads {
            try await state.update { $0.destination = .inPlace }
        }
    }

    /// The URL comes from an open panel, which is the grant itself — so this is
    /// where the bookmark is minted, exactly as opening a folder to tidy is.
    func setDestinationFolder(at url: URL) async throws {
        try refuseProtected(url)
        try await changingWhatWatchingReads {
            let remembered = try await rememberPicked(url)
            try await state.update { current in
                // The dated wrapper is kept across a change of folder: it is a
                // preference about how tidies are filed, not about which folder.
                current.destination = .folder(
                    id: remembered.id,
                    isDated: current.destination.isDated
                )
            }
        }
    }

    func setDestinationIsDated(_ isDated: Bool) async throws {
        try await changingWhatWatchingReads {
            try await state.update { $0.destination = $0.destination.settingDated(isDated) }
        }
    }

    func forgetFolder(id: FolderID) async throws {
        try await changingWhatWatchingReads {
            try await state.forgetFolder(id: id)
        }
        // The folder may have had a reminder, which would otherwise go on
        // firing with nothing left for a tap on it to open.
        await onSchedulesChanged()
    }

    func folderRules(for id: FolderID) async -> [TidyRule] {
        await state.profile(for: id).customRules
    }

    /// The main list as one folder sees it.
    ///
    /// The same layering the planner uses — the list, then the folder's own
    /// changes to it — so what the settings window shows is what a tidy of that
    /// folder will actually do.
    func folderRuleSettings(for id: FolderID) async -> [FolderRuleSetting] {
        let current = await state.currentState()
        let profile = current.folders.first { $0.id == id }?.profile ?? .empty
        let overridden = Set(profile.ruleOverrides.map(\.ruleID))

        return current.globalRules(folderOverrides: profile.ruleOverrides).map {
            FolderRuleSetting(
                setting: RuleSetting(
                    id: $0.id,
                    name: $0.name,
                    isEnabled: $0.isEnabled,
                    destinationSubpath: $0.destinationSubpath
                ),
                isOverridden: overridden.contains($0.id),
                rule: $0
            )
        }
    }

    /// Records only what differs from the main list: a folder is stored when
    /// it is not the list's, and a change that leaves nothing different is no
    /// change, so the rule goes back to following the list.
    func setFolderRuleSetting(_ setting: RuleSetting, for id: FolderID) async throws {
        let listed = await state.currentState().customRules.first { $0.id == setting.id }
        let destination = setting.destinationSubpath == listed?.destinationSubpath
            ? nil
            : setting.destinationSubpath
        let differs = destination != nil || setting.isEnabled != listed?.isEnabled
        try await changingWhatWatchingReads {
            try await state.updateProfile(for: id) { profile in
                profile.ruleOverrides.removeAll { $0.ruleID == setting.id }
                guard differs else { return }
                profile.ruleOverrides.append(
                    RuleOverride(
                        ruleID: setting.id,
                        isEnabled: setting.isEnabled,
                        destinationSubpath: destination
                    )
                )
            }
        }
    }

    func clearFolderRuleSetting(_ ruleID: RuleID, for id: FolderID) async throws {
        try await changingWhatWatchingReads {
            try await state.updateProfile(for: id) { profile in
                profile.ruleOverrides.removeAll { $0.ruleID == ruleID }
            }
        }
    }

    func addFolderRule(_ rule: TidyRule, to id: FolderID, at placement: RulePlacement) async throws {
        try await changingWhatWatchingReads {
            try await state.updateProfile(for: id) { $0.customRules.place(rule, placement) }
        }
    }

    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {
        try await changingWhatWatchingReads {
            try await state.updateProfile(for: id) { profile in
                guard let index = profile.customRules.firstIndex(where: { $0.id == rule.id })
                else { return }
                profile.customRules[index] = rule
            }
        }
    }

    /// Reorders a folder's own rules, the way `setCustomRuleOrder` reorders the
    /// main list: a rule added since the order was read keeps its place at the
    /// end rather than vanishing.
    func setFolderRuleOrder(_ ids: [RuleID], for id: FolderID) async throws {
        let position = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        try await changingWhatWatchingReads {
            try await state.updateProfile(for: id) { profile in
                profile.customRules = profile.customRules.enumerated().sorted { left, right in
                    let leftPosition = position[left.element.id] ?? (ids.count + left.offset)
                    let rightPosition = position[right.element.id] ?? (ids.count + right.offset)
                    return leftPosition < rightPosition
                }
                .map(\.element)
            }
        }
    }

    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {
        try await changingWhatWatchingReads {
            try await state.updateProfile(for: id) { $0.customRules.removeAll { $0.id == ruleID } }
        }
    }

    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws {
        try await changingWhatWatchingReads {
            try await state.updateProfile(for: id) { $0.watchPolicy = policy }
        }
    }

    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {
        try await state.updateProfile(for: id) { $0.schedule = schedule }
        await onSchedulesChanged()
    }

    // MARK: Where one folder files

    func folderDestination(for id: FolderID) async -> FolderDestination {
        let current = await state.currentState()
        guard let setting = current.folders.first(where: { $0.id == id })?.profile.destination
        else {
            return .followingGlobal
        }
        // Resolved here rather than in the view, for the same reason the global
        // one is: the setting holds an id, and a path is the only part of it a
        // person recognises.
        return FolderDestination(
            setting: setting,
            folderPath: setting.folderID.flatMap { destinationID in
                current.folders.first { $0.id == destinationID }?.lastKnownPath
            }
        )
    }

    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {
        try await changingWhatWatchingReads {
            try await state.updateProfile(for: id) { $0.destination = setting }
        }
    }

    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {
        try refuseProtected(url)
        try await changingWhatWatchingReads {
            let remembered = try await rememberPicked(url)
            try await state.updateProfile(for: id) { profile in
                // The dated wrapper survives a change of folder, exactly as it
                // does globally: it is a preference about how tidies are filed,
                // not about which folder they are filed into.
                profile.destination = .folder(
                    id: remembered.id,
                    isDated: profile.destination?.isDated ?? false
                )
            }
        }
    }

    /// Remembers a folder picked in settings the way the window remembers one
    /// opened to tidy: its identity read while the grant is open, then the
    /// bookmark, which gives the grant back. Without the identity, a folder
    /// renamed since it was last seen came back as a second remembered folder.
    private func rememberPicked(_ url: URL) async throws -> RememberedFolder {
        let identity = bookmarks.identity(of: url, origin: .fileImporter)
        let bookmark = try await bookmarks.makeBookmark(for: url, origin: .fileImporter)
        return try await state.remember(url: url, bookmark: bookmark, identity: identity, now: Date())
    }

    /// Refuses a folder macOS needs left as it is, before it becomes a setting.
    ///
    /// Stored, it would be honoured by nothing and refused by every later
    /// preview — with a message about system folders that reads as though the
    /// folder the user just dropped were the problem.
    private func refuseProtected(_ url: URL) throws {
        if let reason = protectedLocations.rejectionReason(forPath: url.path) {
            throw TidyError.folderRefused(reason)
        }
    }

    func reminderHint() async -> String? {
        await reminders.refreshAuthorization()
        return await reminders.currentHint()
    }

    /// Asks the system, and reports what it actually did.
    ///
    /// Nothing is written down. `SMAppService` is the only thing that knows
    /// whether the login item is registered — the user can revoke it in System
    /// Settings without telling the app — so a remembered copy could only ever
    /// be a second answer waiting to disagree with the first.
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState {
        let achieved = await loginItem.setEnabled(isEnabled)
        return LoginItemState(isOn: achieved.isOn, remediation: achieved.remediation)
    }

    /// The login item as it actually stands, read off the main actor.
    ///
    /// `refresh()` is a synchronous round-trip to launchd — its own doc puts it
    /// at 50–200 ms — and this runs on every settings open *and* every time the
    /// app becomes active. `refreshOffMain()` was written for exactly this and
    /// was never called.
    private static func presentation(of service: LoginItemService) async -> LoginItemState {
        await service.refreshOffMain()
        return await MainActor.run {
            LoginItemState(
                isOn: service.status.isOn,
                remediation: service.status.remediation ?? service.lastError
            )
        }
    }
}

private extension [TidyRule] {
    mutating func place(_ rule: TidyRule, _ placement: RulePlacement) {
        switch placement {
        case .last: append(rule)
        case .first: insert(rule, at: 0)
        }
    }
}
