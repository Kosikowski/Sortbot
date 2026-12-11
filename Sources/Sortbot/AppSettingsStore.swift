import Foundation
import TidyApplication
import TidyDomain
import TidyFileSystem
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI
import TidyWorkflow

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
    /// Lets go of a forgotten folder's grant unless History still needs it.
    private let onFolderForgotten: @Sendable () async -> Void
    /// When a folder picked here was last used, for the recent chips.
    private let now: @Sendable () -> Date

    init(
        state: AppStateStore,
        loginItem: LoginItemService,
        reminders: ReminderScheduler,
        protectedLocations: ProtectedLocationPolicy,
        accessGate: any TidyAccessGating,
        bookmarks: any BookmarkMaking = SecurityScopedBookmarks(),
        onSchedulesChanged: @escaping @Sendable () async -> Void = {},
        onWatchedConfigurationChanged: @escaping @Sendable () async -> Void = {},
        onFolderForgotten: @escaping @Sendable () async -> Void = {},
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.now = now
        self.state = state
        self.loginItem = loginItem
        self.reminders = reminders
        self.protectedLocations = protectedLocations
        self.accessGate = accessGate
        self.bookmarks = bookmarks
        self.onSchedulesChanged = onSchedulesChanged
        self.onWatchedConfigurationChanged = onWatchedConfigurationChanged
        self.onFolderForgotten = onFolderForgotten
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

    func changes() -> AsyncStream<Void> {
        state.changes()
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
                    watchPolicy: $0.profile.watchPolicy,
                    schedule: $0.profile.schedule,
                    archivesInsteadOfSorting: $0.profile.archivesInsteadOfSorting,
                    isOnNetworkDrive: DriveKind.isNetwork(path: $0.lastKnownPath)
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

    /// Applies the window's edit to the options as they are stored now, not
    /// as the window last read them.
    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {
        try await changingWhatWatchingReads {
            try await state.update { edit(&$0.options) }
        }
    }

    /// Applies the window's edit inside the write: a file put on the ignore
    /// list from the preview while Settings was open stays on it when
    /// Settings then changes something else here.
    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {
        try await changingWhatWatchingReads {
            try await state.update { edit(&$0.exclusions) }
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
                state.customRules = Self.ordered(state.customRules, by: ids)
            }
        }
    }

    /// The list in the order asked for, with every rule the order does not
    /// name kept beside the rule it followed.
    ///
    /// The order arrives from a window's snapshot, and a rule added since —
    /// from a plan, put first so it beats the kinds — is not in it. It used to
    /// keep "its place at the end", which in a list where the first match wins
    /// is a different rule: one that claims nothing the kinds want. It now
    /// stays where it was relative to the rules around it; one that led the
    /// list still leads it.
    static func ordered(_ rules: [TidyRule], by ids: [RuleID]) -> [TidyRule] {
        let named = Set(ids)
        let byID = Dictionary(rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Each rule the order does not name, under the named rule it came
        // after — or under nil when nothing named came before it.
        var following: [RuleID?: [TidyRule]] = [:]
        var anchor: RuleID?
        for rule in rules {
            if named.contains(rule.id) {
                anchor = rule.id
            } else {
                following[anchor, default: []].append(rule)
            }
        }

        var result = following[nil] ?? []
        var placed: Set<RuleID> = []
        for id in ids where !placed.contains(id) {
            guard let rule = byID[id] else { continue }
            placed.insert(id)
            result.append(rule)
            result.append(contentsOf: following[id] ?? [])
        }
        return result
    }

    /// Replaces a rule in place, so editing one does not move it.
    ///
    /// A rule that is no longer there is not put back: the only way that happens
    /// is the rule being deleted from another window while the editor was open,
    /// and re-adding it would resurrect something the user has just discarded.
    /// It is said, though: returning as if saved closed the editor on an edit
    /// that had gone nowhere.
    func updateCustomRule(_ rule: TidyRule) async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                guard let index = state.customRules.firstIndex(where: { $0.id == rule.id }) else {
                    throw SettingsWriteError.ruleNoLongerExists(rule.id)
                }
                state.customRules[index] = rule
            }
        }
    }

    func deleteCustomRule(id: RuleID) async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                state.customRules.removeAll { $0.id == id }
            }
        }
    }

    func resetRulesToShipped() async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                state.customRules = AppState.firstRun.customRules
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
        // Its grant is kept only while History names a tidy of it; one never
        // tidied, or whose history is cleared, gives the permission up now.
        await onFolderForgotten()
        // The folder may have had a reminder, which would otherwise go on
        // firing with nothing left for a tap on it to open. Queued, not waited
        // for: see `setSchedule`.
        await onSchedulesChanged()
    }

    /// Gives one rule to one folder, or takes it away, by changing the rule's
    /// scope and nothing else about it.
    ///
    /// Worked out inside the write, from the state as it is then: "every folder
    /// but this one" has to name the others, and they are the ones remembered
    /// when the change lands, not when it was asked for.
    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {
        try await changingWhatWatchingReads {
            try await state.update { state in
                // Said rather than skipped: a write that quietly did nothing
                // left the checkbox showing a change no folder would ever see.
                guard state.folders.contains(where: { $0.id == folder }) else {
                    throw SettingsWriteError.folderNoLongerRemembered(folder)
                }
                guard let index = state.customRules.firstIndex(where: { $0.id == ruleID }) else {
                    throw SettingsWriteError.ruleNoLongerExists(ruleID)
                }
                let scope = state.customRules[index].scope
                state.customRules[index].scope = applies
                    ? scope.adding(folder)
                    : scope.removing(folder, known: state.rememberedFolderIDs)
            }
        }
    }

    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {
        try await changingWhatWatchingReads {
            try await updatingProfile(of: id) { $0.archivesInsteadOfSorting = isEnabled }
        }
    }

    /// Applies the edit to the policy as stored, with every file the watch has
    /// learnt was moved back since the folder's settings were opened.
    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws {
        try await changingWhatWatchingReads {
            try await updatingProfile(of: id) { edit(&$0.watchPolicy) }
        }
    }

    /// Writes the schedule, and queues the reminders to follow it.
    ///
    /// Returns once the change is on disk and the reminders are queued — not
    /// once they are registered. The first reminder asks macOS for permission,
    /// and this write used to wait on a person answering that prompt: every
    /// later edit of the folder queued behind it, shown as made and not saved,
    /// and lost if the app was quit first. `reminderHint()` is what waits.
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {
        try await updatingProfile(of: id) { $0.schedule = schedule }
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
            try await updatingProfile(of: id) { $0.destination = setting }
        }
    }

    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {
        try refuseProtected(url)
        try await changingWhatWatchingReads {
            let remembered = try await rememberPicked(url)
            try await updatingProfile(of: id) { profile in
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

    /// Changes one folder's settings, or says the folder has gone.
    ///
    /// The state store's own `updateProfile` passes over a folder it does not
    /// have, which suits the watch writing down what it learnt. A window does
    /// not want that: its change looked saved, and went nowhere.
    private func updatingProfile(
        of id: FolderID,
        _ transform: @escaping @Sendable (inout FolderProfile) -> Void
    ) async throws {
        try await state.update { state in
            guard let index = state.folders.firstIndex(where: { $0.id == id }) else {
                throw SettingsWriteError.folderNoLongerRemembered(id)
            }
            transform(&state.folders[index].profile)
        }
    }

    /// Remembers a folder picked in settings the way the window remembers one
    /// opened to tidy: its identity read while the grant is open, then the
    /// bookmark, which gives the grant back. Without the identity, a folder
    /// renamed since it was last seen came back as a second remembered folder.
    private func rememberPicked(_ url: URL) async throws -> RememberedFolder {
        let identity = bookmarks.identity(of: url, origin: .fileImporter)
        let bookmark = try await bookmarks.makeBookmark(for: url, origin: .fileImporter)
        return try await state.remember(url: url, bookmark: bookmark, identity: identity, now: now())
    }

    /// Refuses a folder macOS needs left as it is, before it becomes a setting.
    ///
    /// Stored, it would be honoured by nothing and refused by every later
    /// preview — with a message about system folders that reads as though the
    /// folder the user just dropped were the problem.
    ///
    /// Refused *as a destination*: the reason said is about filing into the
    /// folder, which is what the person just asked for — "can't tidy your home
    /// folder" read as though they had asked for something else.
    private func refuseProtected(_ url: URL) throws {
        if let reason = protectedLocations.rejectionReason(forPath: url.path) {
            throw TidyError.destinationRefused(reason)
        }
    }

    /// What there is to say about reminders once every queued change has been
    /// applied — after the permission prompt, if one is up.
    func reminderHint() async -> String? {
        await reminders.settled()
        await reminders.refreshAuthorization()
        // Allowed in System Settings since the reminders were last set up:
        // they are set up now, not at the next edit, which may never come.
        if await reminders.awaitsPermissionNowGiven {
            await onSchedulesChanged()
            await reminders.settled()
        }
        return await reminders.currentHint()
    }

    /// Asks the system, and reports what it actually did.
    ///
    /// Nothing is written down. `SMAppService` is the only thing that knows
    /// whether the login item is registered — the user can revoke it in System
    /// Settings without telling the app — so a remembered copy could only ever
    /// be a second answer waiting to disagree with the first.
    ///
    /// A refusal is said here and only here, while the person is looking at
    /// the switch they just pressed. The status's own advice comes first,
    /// being the more specific — approve it, move the app — and the refusal
    /// otherwise: `.notRegistered` has none, so the first refusal used to
    /// arrive as "macOS did not apply that change".
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState {
        let change = await loginItem.setEnabled(isEnabled)
        return LoginItemState(
            isOn: change.status.isOn,
            remediation: change.status.remediation ?? change.failure
        )
    }

    /// The login item as it actually stands, read off the main actor.
    ///
    /// `refresh()` is a synchronous round-trip to launchd — its own doc puts it
    /// at 50–200 ms — and this runs on every settings open *and* every time the
    /// app becomes active. `refreshOffMain()` was written for exactly this and
    /// was never called.
    ///
    /// The status's own advice and nothing else. Falling back to the last
    /// refusal put the system's sentence under the switch for good — even
    /// beside a switch that was on, once the person had enabled the item in
    /// System Settings — since only another write ever cleared it.
    private static func presentation(of service: LoginItemService) async -> LoginItemState {
        await service.refreshOffMain()
        return await MainActor.run {
            LoginItemState(isOn: service.status.isOn, remediation: service.status.remediation)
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
