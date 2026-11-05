public import Foundation
public import TidyApplication
public import Observation
public import TidyDomain

/// Edits what one folder does differently from every other: which rules of
/// the list it uses, where it files, whether it is watched or swept.
///
/// A rule is never edited *for* a folder here. It is one rule, given to
/// folders; this folder can take it or leave it, and changing what it does
/// changes it everywhere it applies — which the editor says.
@MainActor
@Observable
public final class FolderProfileViewModel: Identifiable {
    public let id: FolderID
    public let displayName: String
    public let isOnNetworkDrive: Bool
    /// The whole list, in its order, which is the order this folder checks
    /// the ones it uses.
    public private(set) var rules: [TidyRule] = []
    /// Every folder the app remembers, for the editor's scope.
    public private(set) var folders: [FolderSummary] = []
    /// Swept into dated folders instead of sorted.
    public private(set) var hasArchiveSweep: Bool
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

    /// Counts reads of the store, so one that started before another and
    /// finished after it is dropped rather than put back over the newer one.
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var changeWatch: Task<Void, Never>?
    /// Writes asked for and not yet finished. Their edits are on screen
    /// already and not yet in the store, so a reading taken meanwhile would
    /// put the old values back for a moment.
    @ObservationIgnored private var pendingWrites = 0
    /// Set when a reading was passed over for a write in flight, so the
    /// store is read once the last of them has finished.
    @ObservationIgnored private var loadWhenWritesSettle = false
    /// When the user forgets a file they moved back, stamped on the policy so
    /// the tidies before it are no longer taken as evidence.
    private let now: @Sendable () -> Date

    /// A rule asked for from this folder's plan, to open once loaded.
    @ObservationIgnored private var ruleToOpen: RuleID?
    /// A rule drawn out because it was asked for from the plan.
    public private(set) var highlightedRule: RuleID?

    public init(
        folder: FolderSummary,
        store: any SettingsStoring,
        suggester: (any RuleSuggesting)? = nil,
        now: @escaping @Sendable () -> Date = Date.init,
        opening rule: RuleID? = nil,
        onChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.now = now
        isOnNetworkDrive = folder.isOnNetworkDrive
        self.id = folder.id
        self.displayName = folder.displayName
        self.watchPolicy = folder.watchPolicy
        self.schedule = folder.schedule
        self.hasArchiveSweep = folder.archivesInsteadOfSorting
        self.store = store
        self.suggester = suggester
        self.ruleToOpen = rule
        self.onChange = onChange
    }

    /// The rule asked for from the plan, once loaded, and only once: an editor
    /// on it. The archive sweep has no editor — it is the switch below — so it
    /// is drawn out instead, as is a rule the sentence builder cannot hold.
    public func takeRuleToOpen() -> RuleEditorViewModel? {
        guard let id = ruleToOpen else { return nil }
        ruleToOpen = nil
        if id == KindRules.desktopArchive().id {
            highlightedRule = id
            return nil
        }
        guard let rule = rules.first(where: { $0.id == id }) else { return nil }
        if let editor = makeRuleEditor(editing: rule) { return editor }
        highlightedRule = id
        message = localised(
            "“\(rule.name)” does more than the sentence builder can show, so it can't be edited here. Delete it and write a new one to change it."
        )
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
        pendingWrites += 1
        defer { writeSettled() }
        return try await task.value
    }

    /// Reads the store once the last write in flight has finished, when a
    /// reading was passed over for one: whatever else changed meanwhile —
    /// another window, the watch — is shown then.
    ///
    /// A write that failed is its caller's to put right, as it always was;
    /// what it puts back is what was shown before it, and no reading can
    /// have landed in between.
    private func writeSettled() {
        pendingWrites -= 1
        guard pendingWrites == 0, loadWhenWritesSettle else { return }
        loadWhenWritesSettle = false
        // A task of its own, so it lands after the caller has finished with
        // the write's answer, not before.
        Task { await self.load() }
    }

    /// Whether this folder uses a rule of the list.
    public func applies(_ rule: TidyRule) -> Bool {
        rule.scope.includes(id)
    }

    /// How many rules this folder uses, out of those switched on.
    public var ruleUse: RuleUse {
        RuleUse.counting(list: rules, folder: id, sweeps: hasArchiveSweep)
    }

    public var summary: String {
        if hasArchiveSweep {
            return localised("\(displayName) is swept into dated folders instead of being sorted.")
        }
        let use = ruleUse
        guard use.differs else { return localised("\(displayName) uses every rule in the list.") }
        let applied = use.applied
        let listed = use.listed
        // Numbers without a noun after them, so neither language needs a
        // plural form chosen by one count and a case chosen by the other.
        return localised("Rules \(displayName) uses: \(applied) of \(listed).")
    }

    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let snapshot = await store.snapshot()
        let hint = await store.reminderHint()
        let filing = await store.folderDestination(for: id)
        guard generation == loadGeneration else { return }
        guard pendingWrites == 0 else {
            loadWhenWritesSettle = true
            return
        }

        rules = snapshot.customRules
        folders = snapshot.folders
        // Everything the store holds for this folder, not only the sweep: the
        // watch learns files moved back by itself while this sheet is open,
        // and a policy shown from the moment the sheet opened was the one the
        // next change here wrote back, without them.
        if let folder = snapshot.folders.first(where: { $0.id == id }) {
            hasArchiveSweep = folder.archivesInsteadOfSorting
            watchPolicy = folder.watchPolicy
            schedule = folder.schedule
        }
        reminderHint = hint
        destination = filing
        startFollowingChanges()
    }

    /// Stops following the store with the window that showed it, rather than
    /// at the next change, which may be a long way off.
    isolated deinit {
        changeWatch?.cancel()
    }

    /// Reads the folder's settings again whenever the store says they changed.
    private func startFollowingChanges() {
        guard changeWatch == nil else { return }
        let changes = store.changes()
        changeWatch = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                await self.load()
            }
        }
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

    // MARK: Which rules this folder uses

    /// Gives a rule of the list to this folder, or takes it away. The rule
    /// itself, and every other folder, stay exactly as they were.
    public func setApplies(_ applies: Bool, rule ruleID: RuleID) async {
        // Shown at once, worked out the way the store will: the reload below
        // reads the whole snapshot, login item and all, which is a round trip
        // to launchd a checkbox should not wait on. It then shows what was
        // stored, which is what a refused write leaves.
        if let index = rules.firstIndex(where: { $0.id == ruleID }) {
            let scope = rules[index].scope
            rules[index].scope = applies
                ? scope.adding(id)
                : scope.removing(id, known: Set(folders.map(\.id)))
        }
        do {
            try await inOrder { [store, id] in
                try await store.setRule(ruleID, appliesTo: id, applies)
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

    /// Offers to open Sortbot at login, if it is not already set to.
    ///
    /// Raised at the moment it starts to matter and nowhere else: watching a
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
            "Sortbot has to be running to watch a folder or remind you about one. Open it at login?"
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

    /// Every folder a rule in the list already files into.
    var knownFolders: [String] {
        RuleEditorViewModel.knownFolders(in: rules.map(\.destinationSubpath))
    }

    /// An editor for a new rule, given to this folder to start with.
    public func makeRuleEditor() -> RuleEditorViewModel {
        RuleEditorViewModel(
            store: store,
            suggester: suggester,
            folderID: id,
            folderName: displayName,
            folders: folders,
            knownFolders: knownFolders
        ) { [weak self] in
            await self?.load()
            await self?.onChange()
        }
    }

    /// An editor opened on a rule of the list, or `nil` when the sentence
    /// builder cannot hold it exactly. It is the rule everywhere it applies,
    /// and the editor says so.
    public func makeRuleEditor(editing rule: TidyRule) -> RuleEditorViewModel? {
        RuleEditorViewModel(
            editing: rule,
            store: store,
            suggester: suggester,
            folderID: id,
            folderName: displayName,
            folders: folders,
            knownFolders: knownFolders,
            neighbours: rules
        ) { [weak self] in
            await self?.load()
            await self?.onChange()
        }
    }

    /// Turning watching on is the moment the app starts looking at a folder by
    /// itself, so it is opt-in per folder and never implied by anything else.
    public func setWatching(_ isEnabled: Bool) async {
        await applyWatchEdit { $0.isEnabled = isEnabled }
    }

    public func setGracePeriod(seconds: Int) async {
        await applyWatchEdit { $0.gracePeriodSeconds = seconds }
    }

    /// Lets a file the user moved back be tidied again, for good: the tidies
    /// it was judged moved back from stop counting as evidence, or the next
    /// read of the folder would learn it all over again.
    public func forgetException(_ relativePath: String) async {
        let moment = now()
        await applyWatchEdit { $0.forgetException(relativePath, at: moment) }
    }

    /// Shown at once, then sent as the edit itself, so the store applies it to
    /// the policy as it stands — with whatever the watch learnt since this
    /// sheet last read it.
    private func applyWatchEdit(_ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async {
        let previous = watchPolicy
        edit(&watchPolicy)
        let turnedOn = watchPolicy.isEnabled && !previous.isEnabled
        do {
            try await inOrder { [store, id] in
                try await store.updateWatchPolicy(for: id, edit)
            }
            message = nil
            if turnedOn {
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

    /// Sweeping and sorting are different intentions, so this is offered per
    /// folder rather than mixed into the categories.
    public func setArchiveSweep(_ isEnabled: Bool) async {
        let previous = hasArchiveSweep
        hasArchiveSweep = isEnabled
        do {
            try await inOrder { [store, id] in
                try await store.setArchiveSweep(isEnabled, for: id)
            }
            message = nil
        } catch {
            hasArchiveSweep = previous
            message = localised(
                "The archive sweep could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        await load()
        await onChange()
    }
}
