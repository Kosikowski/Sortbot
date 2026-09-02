internal import Foundation
public import Observation
public import TidyDomain
public import TidyIntelligence

/// Edits what one folder does differently from the global rules.
@MainActor
@Observable
public final class FolderProfileViewModel: Identifiable {
    public let id: FolderID
    public let displayName: String
    public private(set) var rules: [TidyRule] = []
    public private(set) var watchPolicy: WatchPolicy
    public private(set) var schedule: TidySchedule
    /// Set when reminders cannot actually be delivered, so the switch explains
    /// itself rather than silently doing nothing.
    public private(set) var reminderHint: String?
    public private(set) var message: String?

    private let store: any SettingsStoring
    private let suggester: (any RuleSuggesting)?
    private let onChange: @MainActor () async -> Void

    public init(
        folder: FolderSummary,
        store: any SettingsStoring,
        suggester: (any RuleSuggesting)? = nil,
        onChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.id = folder.id
        self.displayName = folder.displayName
        self.watchPolicy = folder.watchPolicy
        self.schedule = folder.schedule
        self.store = store
        self.suggester = suggester
        self.onChange = onChange
    }

    public var usesGlobalRulesOnly: Bool {
        rules.isEmpty
    }

    public var summary: String {
        guard !rules.isEmpty else { return localised("\(displayName) uses the global rules.") }
        let own = localised("\(rules.count) rules")
        return localised("\(displayName) adds \(own) of its own, which take priority.")
    }

    public func load() async {
        rules = await store.folderRules(for: id)
        reminderHint = await store.reminderAuthorizationHint()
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
        BuiltInCategories.desktopArchive().destinationDirectory(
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
            try await store.setSchedule(updated, for: id)
            message = nil
        } catch {
            schedule = previous
            message = localised(
                "The reminder could not be changed: \(FailureMessage.text(for: error))"
            )
        }
        reminderHint = await store.reminderAuthorizationHint()
        await onChange()
    }

    public func makeRuleEditor() -> RuleEditorViewModel {
        RuleEditorViewModel(
            store: store,
            suggester: suggester,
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
                try await store.addFolderRule(BuiltInCategories.desktopArchive(), to: id)
            } else {
                try await store.deleteFolderRule(RuleID("builtin.desktoparchive"), from: id)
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

    public func deleteRule(_ ruleID: RuleID) async {
        do {
            try await store.deleteFolderRule(ruleID, from: id)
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
