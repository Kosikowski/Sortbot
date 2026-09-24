public import Foundation
public import TidyApplication
public import Observation
public import TidyDomain

/// Edits what one folder does differently from the global rules.
@MainActor
@Observable
public final class FolderProfileViewModel: Identifiable {
    public let id: FolderID
    public let displayName: String
    public private(set) var rules: [TidyRule] = []
    /// The main rule list as this folder sees it.
    public private(set) var ruleSettings: [FolderRuleSetting] = []
    public private(set) var watchPolicy: WatchPolicy
    public private(set) var schedule: TidySchedule
    /// Where this folder files what it moves (spec 03 §5.3), which is the
    /// global setting until this folder says otherwise.
    public private(set) var destination: FolderDestination = .followingGlobal
    /// Set when reminders cannot actually be delivered, so the switch explains
    /// itself rather than silently doing nothing.
    public private(set) var reminderHint: String?
    public private(set) var message: String?

    /// Set when the user has just asked for something the app has to be running
    /// to do, and it is not set to run.
    ///
    /// An offer, never an action: spec 03 §4.8 makes launch-at-login
    /// user-initiated, so this puts the sentence and the button in front of the
    /// person at the one moment it means anything to them — and takes no for an
    /// answer.
    public private(set) var launchAtLoginOffer: String?
    /// Whether the offer has already been made in this editor, so switching
    /// watching off and on again does not ask twice.
    @ObservationIgnored private var hasOfferedLaunchAtLogin = false

    private let store: any SettingsStoring
    private let suggester: (any RuleSuggesting)?
    private let onChange: @MainActor () async -> Void

    /// The last write asked for, so the next one queues behind it — the same
    /// discipline `SettingsViewModel` keeps, for the same reason. Each change
    /// here writes a whole value, and two quick ones reaching the store in the
    /// wrong order leave the older one stored while the screen shows the newer.
    @ObservationIgnored private var lastWrite: Task<Void, Never>?

    /// A rule asked for from this folder's plan, to open once loaded.
    @ObservationIgnored private var ruleToOpen: RuleID?
    /// A rule of the main list this folder has changed for itself, drawn out
    /// because it was asked for from the plan.
    public private(set) var highlightedRule: RuleID?

    public init(
        folder: FolderSummary,
        store: any SettingsStoring,
        suggester: (any RuleSuggesting)? = nil,
        opening rule: RuleID? = nil,
        onChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.id = folder.id
        self.displayName = folder.displayName
        self.watchPolicy = folder.watchPolicy
        self.schedule = folder.schedule
        self.store = store
        self.suggester = suggester
        self.ruleToOpen = rule
        self.onChange = onChange
    }

    /// The rule asked for from the plan, once loaded, and only once: an editor
    /// for one of this folder's own rules. One of the main list this folder
    /// has changed is drawn out where that change is made, and one the editor
    /// cannot hold says so.
    public func takeRuleToOpen() -> RuleEditorViewModel? {
        guard let id = ruleToOpen else { return nil }
        ruleToOpen = nil
        if let rule = rules.first(where: { $0.id == id }) {
            if let editor = makeRuleEditor(editing: rule) { return editor }
            message = localised(
                "“\(rule.name)” does more than the sentence builder can show, so it can't be edited here. Delete it and write a new one to change it."
            )
        } else if let setting = ruleSettings.first(where: { $0.id == id }) {
            highlightedRule = id
            message = localised(
                "“\(setting.setting.name)” is set for this folder under The main list, in this folder. Change it there to change this folder's plan."
            )
        }
        return nil
    }

    /// Runs a store write once every write asked for before it has finished.
    private func inOrder<T: Sendable>(
        _ write: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let previous = lastWrite
        let task = Task<T, any Error> {
            _ = await previous?.value
            return try await write()
        }
        lastWrite = Task { _ = try? await task.value }
        return try await task.value
    }

    /// True when this folder adds no rules of its own. Named for what it
    /// measures rather than for "global only", which also depends on its
    /// changes to the main list and is `FolderSummary.usesGlobalRulesOnly`'s job.
    public var hasNoOwnRules: Bool {
        rules.isEmpty
    }

    /// The rules of the main list this folder has taken into its own hands.
    public var overriddenRuleCount: Int {
        ruleSettings.count(where: \.isOverridden)
    }

    public var summary: String {
        let ownRules = rules.count
        let changed = overriddenRuleCount
        // Counted words in their own right, so Polish gets its three plural
        // forms rather than an "s" appended to an English noun.
        let ruleText = localised("\(ownRules) rules")
        let changedText = localised("\(changed) rules from the main list")

        switch (ownRules, changed) {
        case (0, 0):
            return localised("\(displayName) uses the global rules.")
        case (0, _):
            return localised("\(displayName) changes \(changedText) for itself.")
        case (1, 0):
            // The relative clause agrees with one rule, in both languages.
            return localised("\(displayName) adds a rule of its own, which takes priority.")
        case (_, 0):
            return localised("\(displayName) adds \(ruleText) of its own, which take priority.")
        default:
            return localised(
                "\(displayName) adds \(ruleText) of its own and changes \(changedText)."
            )
        }
    }

    public func load() async {
        rules = await store.folderRules(for: id)
        ruleSettings = await store.folderRuleSettings(for: id)
        reminderHint = await store.reminderHint()
        destination = await store.folderDestination(for: id)
    }

    // MARK: Where this folder files

    /// Hands filing back to the global setting, later changes to it included.
    public func setDestinationFollowsGlobal() async {
        await applyDestination(nil)
    }

    /// Files this folder's tidies into itself, whatever every other folder does.
    public func setDestinationInPlace() async {
        await applyDestination(.inPlace)
    }

    public func setDestinationIsDated(_ isDated: Bool) async {
        // Only a folder that names somewhere to file into has a wrapper to
        // date; in place, a dated folder inside the folder being tidied is the
        // archive sweep, which is its own rule.
        guard let setting = destination.setting, setting.folderID != nil else { return }
        await applyDestination(setting.settingDated(isDated))
    }

    /// The open panel is the grant, so the store mints the bookmark; only it
    /// knows which folder id the grant ended up under, which is why this
    /// re-reads rather than guessing.
    public func setDestinationFolder(at url: URL) async {
        do {
            try await inOrder { [store, id] in
                try await store.setFolderDestinationFolder(at: url, for: id)
            }
            message = nil
        } catch {
            message = localised(
                "That folder could not be set as the destination: \(FailureMessage.text(for: error))"
            )
        }
        destination = await store.folderDestination(for: id)
        await onChange()
    }

    private func applyDestination(_ setting: DestinationSetting?) async {
        do {
            try await inOrder { [store, id] in
                try await store.setFolderDestination(setting, for: id)
            }
            message = nil
        } catch {
            message = localised(
                "Where this folder files could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        destination = await store.folderDestination(for: id)
        await onChange()
    }

    // MARK: The main list, for this folder only

    /// Switches a rule of the main list off — or back on — for this folder alone.
    public func setRuleEnabled(_ isEnabled: Bool, id ruleID: RuleID) async {
        guard var setting = ruleSettings.first(where: { $0.id == ruleID })?.setting else {
            return
        }
        setting.isEnabled = isEnabled
        await applyRuleSetting(setting)
    }

    /// Points a rule of the main list somewhere else for this folder alone.
    public func setRuleDestination(_ destination: String, id ruleID: RuleID) async {
        guard var setting = ruleSettings.first(where: { $0.id == ruleID })?.setting else {
            return
        }

        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        // The same two guards the global editor has. An empty destination would
        // move files to the folder root, and one that climbs out of the folder
        // being tidied can never be honoured.
        guard !trimmed.isEmpty else {
            message = localised("A rule needs a folder name.")
            return
        }
        guard let sanitised = RelativePath.sanitisedDirectory(trimmed) else {
            message = localised("A folder name can't step outside the folder being tidied.")
            return
        }

        setting.destinationSubpath = sanitised
        await applyRuleSetting(setting)
    }

    /// Where a rule of the main list files for this folder right now.
    ///
    /// A rejected edit leaves the stored value untouched, so the field that was
    /// typed into has nothing to observe changing; it reads the truth back from
    /// here instead of going on showing what was refused.
    public func destination(forRule ruleID: RuleID) -> String? {
        ruleSettings.first { $0.id == ruleID }?.setting.destinationSubpath
    }

    /// Hands a rule back to the main list, later changes to it included.
    public func resetRule(id ruleID: RuleID) async {
        do {
            try await inOrder { [store, id] in
                try await store.clearFolderRuleSetting(ruleID, for: id)
            }
            message = nil
        } catch {
            message = localised(
                "That rule could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        await load()
        await onChange()
    }

    private func applyRuleSetting(_ setting: RuleSetting) async {
        do {
            try await inOrder { [store, id] in
                try await store.setFolderRuleSetting(setting, for: id)
            }
            message = nil
        } catch {
            message = localised(
                "That rule could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        await load()
        await onChange()
    }

    public var scheduleDescription: String {
        schedule.isEnabled ? Self.describe(schedule) : localised("No reminder set")
    }

    /// How the schedule reads in the settings window.
    ///
    /// The time is formatted for the reader, not written out: "17:00" is right
    /// only where a 24-hour clock is, and the same schedule should read "5 PM"
    /// for someone whose Mac is set to a 12-hour one.
    static func describe(_ schedule: TidySchedule, calendar: Calendar = .current) -> String {
        // The style has to be told the calendar's locale and time zone.
        // `Date.formatted(date:time:)` quietly uses the *system's* instead, so a
        // time built in one zone comes back rendered in another.
        let time = schedule.timeOfDay(calendar: calendar).formatted(
            Date.FormatStyle(
                date: .omitted,
                time: .shortened,
                locale: calendar.locale ?? .current,
                calendar: calendar,
                timeZone: calendar.timeZone
            )
        )

        guard let weekday = schedule.weekday else {
            return localised("Every day at \(time)")
        }

        let names = calendar.weekdaySymbols
        let index = weekday - 1
        guard names.indices.contains(index) else {
            return localised("Every day at \(time)")
        }
        return localised("Every \(names[index]) at \(time)")
    }

    /// One weekday as the reminder picker offers it.
    ///
    /// Takes the calendar for the same reason `describe(_:calendar:)` does: the
    /// names come from the reader's locale, and a test that cannot pin one is
    /// testing whatever Mac it runs on.
    static func weekdayName(_ weekday: Int, calendar: Calendar = .current) -> String {
        let symbols = calendar.weekdaySymbols
        let index = weekday - 1
        return symbols.indices.contains(index)
            ? localised("Every \(symbols[index])")
            : localised("That day")
    }

    /// The folder this month's files would be swept into.
    ///
    /// Asked of the rule itself rather than written into the copy: a month
    /// spelled out in the catalog is right for one month and quietly wrong for
    /// every one after it, and a hand-built example would drift from what the
    /// sweep actually does.
    static func archiveSweepExample(now: Date = Date(), calendar: Calendar = .current) -> String {
        KindRules.desktopArchive().destinationDirectory(
            for: FileCandidate(relativePath: "example", modifiedAt: now),
            calendar: calendar
        )
    }

    /// What the archive sweep does, with an example folder from this month.
    static func archiveSweepDescription(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let example = archiveSweepExample(now: now, calendar: calendar)
        return localised(
            "Files go to “\(example)” by the month they were last changed, instead of being sorted by kind."
        )
    }

    /// A reminder only ever offers; it never tidies on its own, which is why
    /// turning it on asks for nothing more than permission to notify.
    public func setScheduleEnabled(_ isEnabled: Bool) async {
        var updated = schedule
        updated.isEnabled = isEnabled
        await applySchedule(updated)
    }

    public func setScheduleCadence(_ cadence: TidySchedule.Cadence) async {
        var updated = schedule
        updated.cadence = cadence
        await applySchedule(updated)
    }

    public func setScheduleTime(hour: Int, minute: Int) async {
        var updated = schedule
        updated.hour = hour
        updated.minute = minute
        await applySchedule(updated)
    }

    private func applySchedule(_ updated: TidySchedule) async {
        let previous = schedule
        schedule = updated
        do {
            try await inOrder { [store, id] in
                try await store.setSchedule(updated, for: id)
            }
            message = nil
            if updated.isEnabled, !previous.isEnabled {
                await offerLaunchAtLoginIfNeeded()
            }
        } catch {
            schedule = previous
            message = localised(
                "The reminder could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        reminderHint = await store.reminderHint()
        await onChange()
    }

    // MARK: Being here to do it

    /// Offers to open TidyFolder at login, if it is not already set to.
    ///
    /// Raised at the moment it starts to mattter and nowhere else: watching a
    /// folder and sending a reminder are both things a quit app cannot do, and
    /// until one of them is switched on there is nothing to explain. Asked of
    /// the system rather than remembered, because the user can revoke the login
    /// item in System Settings without telling the app.
    private func offerLaunchAtLoginIfNeeded() async {
        guard !hasOfferedLaunchAtLogin else { return }
        // The whole snapshot for one field, deliberately: `loginItem` on it is
        // the system's live answer, and a second, narrower way to ask would be
        // a second answer waiting to disagree with the first.
        guard !(await store.snapshot().loginItem.isOn) else { return }

        hasOfferedLaunchAtLogin = true
        launchAtLoginOffer = localised(
            "Tidy Folders has to be running to watch a folder or remind you about one. Open it at login?"
        )
    }

    /// Takes the offer up. Reports what the system actually did, which is not
    /// always what was asked — macOS may want the item approved first.
    public func acceptLaunchAtLoginOffer() async {
        launchAtLoginOffer = nil
        do {
            let achieved = try await store.setLaunchAtLogin(true)
            message = achieved.isOn
                ? nil
                : (achieved.remediation ?? localised("macOS did not apply that change."))
        } catch {
            message = localised(
                "Could not change the login item: \(FailureMessage.text(for: error))"
            )
        }
    }

    public func declineLaunchAtLoginOffer() {
        launchAtLoginOffer = nil
    }

    /// Every folder this folder's rules — its own and the built-in ones as it
    /// sees them — already file into.
    var knownFolders: [String] {
        RuleEditorViewModel.knownFolders(
            in: ruleSettings.map(\.setting.destinationSubpath) + rules.map(\.destinationSubpath)
        )
    }

    public func makeRuleEditor() -> RuleEditorViewModel {
        RuleEditorViewModel(
            store: store,
            suggester: suggester,
            folderID: id,
            folderName: displayName,
            knownFolders: knownFolders
        ) { [weak self] in
            await self?.load()
            await self?.onChange()
        }
    }

    /// An editor opened on one of this folder's own rules, or `nil` when the
    /// sentence builder cannot hold it exactly — the archive sweep, for one,
    /// whose condition matches everything and decomposes to no clauses at all.
    public func makeRuleEditor(editing rule: TidyRule) -> RuleEditorViewModel? {
        RuleEditorViewModel(
            editing: rule,
            store: store,
            suggester: suggester,
            folderID: id,
            folderName: displayName,
            knownFolders: knownFolders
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
            try await inOrder { [store, id] in
                try await store.setWatchPolicy(policy, for: id)
            }
            message = nil
            if policy.isEnabled, !previous.isEnabled {
                await offerLaunchAtLoginIfNeeded()
            }
        } catch {
            watchPolicy = previous
            message = localised(
                "Watching could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        await onChange()
    }

    public var hasArchiveSweep: Bool {
        rules.contains { $0.id == RuleID("builtin.desktoparchive") }
    }

    /// Sweeping and sorting are different intentions, so this is offered per
    /// folder rather than mixed into the categories.
    public func setArchiveSweep(_ isEnabled: Bool) async {
        do {
            if isEnabled {
                try await inOrder { [store, id] in
                    try await store.addFolderRule(KindRules.desktopArchive(), to: id)
                }
            } else {
                try await inOrder { [store, id] in
                    try await store.deleteFolderRule(RuleID("builtin.desktoparchive"), from: id)
                }
            }
            message = nil
        } catch {
            message = localised(
                "The archive sweep could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        await load()
        await onChange()
    }

    /// Switches one of this folder's own rules on or off — kept, for when it
    /// is wanted again, rather than deleted and rewritten.
    public func setOwnRuleEnabled(_ isEnabled: Bool, id ruleID: RuleID) async {
        guard var rule = rules.first(where: { $0.id == ruleID }) else { return }
        rule.isEnabled = isEnabled
        let updated = rule
        do {
            try await inOrder { [store, id] in
                try await store.updateFolderRule(updated, in: id)
            }
            message = nil
        } catch {
            message = localised(
                "That rule could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        await load()
        await onChange()
    }

    /// Reorders this folder's own rules: they are checked in this order,
    /// ahead of the main list.
    public func moveOwnRules(fromOffsets source: IndexSet, toOffset destination: Int) async {
        rules.move(fromOffsets: source, toOffset: destination)
        let order = rules.map(\.id)
        do {
            try await inOrder { [store, id] in
                try await store.setFolderRuleOrder(order, for: id)
            }
            message = nil
        } catch {
            message = localised(
                "That rule could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        await load()
        await onChange()
    }

    public func deleteRule(_ ruleID: RuleID) async {
        do {
            try await inOrder { [store, id] in
                try await store.deleteFolderRule(ruleID, from: id)
            }
            message = nil
        } catch {
            message = localised(
                "The rule could not be deleted: \(FailureMessage.text(for: error))"
            )
        }
        await load()
        await onChange()
    }
}
