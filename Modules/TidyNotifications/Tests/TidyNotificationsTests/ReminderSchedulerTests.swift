import Foundation
import Testing
import TidyDomain
import UserNotifications
@testable import TidyNotifications

/// Stands in for whatever the notification centre says no with.
private enum CentreRefusal: Error {
    case refused
}

private actor BackendSpy: ReminderBackend {
    var authorization: ReminderAuthorization
    private(set) var requestCount = 0
    private(set) var scheduled: [[Reminder]] = []
    private(set) var cancelCount = 0
    /// What answering the permission prompt yields.
    var grantOnRequest: ReminderAuthorization = .allowed
    /// Folders the centre refuses to file, so a partial result has something to
    /// be partial about.
    private var refusedFolders: Set<String> = []

    init(authorization: ReminderAuthorization = .notDetermined) {
        self.authorization = authorization
    }

    func currentAuthorization() async -> ReminderAuthorization { authorization }

    func requestAuthorization() async -> ReminderAuthorization {
        requestCount += 1
        authorization = grantOnRequest
        return authorization
    }

    func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
        scheduled.append(reminders)
        return ReminderSchedulingOutcome(
            scheduled: reminders.filter { !refusedFolders.contains($0.folderName) },
            unscheduled: reminders
                .filter { refusedFolders.contains($0.folderName) }
                .map { UnscheduledReminder(reminder: $0, reason: .refused(CentreRefusal.refused)) }
        )
    }

    func cancelAll() async {
        cancelCount += 1
    }

    private(set) var withdrawCount = 0

    func withdrawPending() async {
        withdrawCount += 1
    }

    func setGrant(_ value: ReminderAuthorization) { grantOnRequest = value }
    /// Stands in for the user changing their mind in System Settings.
    func setAuthorization(_ value: ReminderAuthorization) { authorization = value }
    func setRefusedFolders(_ names: Set<String>) { refusedFolders = names }
}

private func reminder(
    _ name: String,
    enabled: Bool = true,
    weekday: Int? = nil,
    hour: Int = 17,
    minute: Int = 0
) -> Reminder {
    Reminder(
        folderID: FolderID(),
        folderName: name,
        schedule: TidySchedule(
            isEnabled: enabled,
            cadence: weekday.map { .weekly(weekday: $0) } ?? .daily,
            hour: hour,
            minute: minute
        )
    )
}

/// A Gregorian calendar pinned to one zone, so "soonest" means the same thing
/// wherever the suite is run.
private func calendar(in zone: String) throws -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: zone))
    return calendar
}

private func moment(
    _ calendar: Calendar,
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int = 0
) throws -> Date {
    try #require(calendar.date(from: DateComponents(
        year: year, month: month, day: day, hour: hour, minute: minute
    )))
}

@Suite("ReminderScheduler")
struct ReminderSchedulerTests {
    @Test("Permission is asked for only when a reminder is actually being set")
    func asksOnlyWhenNeeded() async {
        let backend = BackendSpy()
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.refreshAuthorization()

        // Merely looking at the state must not put a prompt in front of anyone.
        #expect(await backend.requestCount == 0)
    }

    @Test("Setting a reminder asks for permission and registers it")
    func schedulesAfterPermission() async {
        let backend = BackendSpy()
        let scheduler = ReminderScheduler(backend: backend)

        let outcome = await scheduler.apply([reminder("Downloads")])

        #expect(await backend.requestCount == 1)
        #expect(await backend.scheduled.count == 1)
        #expect(await backend.scheduled.first?.map(\.folderName) == ["Downloads"])
        #expect(outcome.unscheduled.isEmpty)
        #expect(outcome.scheduled.map(\.folderName) == ["Downloads"])
    }

    @Test("A refused prompt registers nothing and says why")
    func refusedPermission() async throws {
        let backend = BackendSpy()
        await backend.setGrant(.denied)
        let scheduler = ReminderScheduler(backend: backend)

        let outcome = await scheduler.apply([reminder("Downloads")])

        #expect(await backend.scheduled.isEmpty)
        #expect(await scheduler.currentAuthorization() == .denied)
        #expect(ReminderAuthorization.denied.remediation?.contains("System Settings") == true)
        #expect(!outcome.unscheduled.isEmpty)
        guard case .notPermitted(.denied) = try #require(outcome.unscheduled.first).reason else {
            Issue.record("a reminder left out for want of permission should say so")
            return
        }
    }

    @Test("Permission taken away in System Settings is noticed on the next apply")
    func revocationIsNoticedWhenScheduling() async throws {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.apply([reminder("Downloads")])
        #expect(await backend.scheduled.count == 1)

        // Switched off in System Settings, which announces itself to nobody.
        await backend.setAuthorization(.denied)
        let outcome = await scheduler.apply([reminder("Downloads")])

        // Nothing new registered, and the caller is told rather than left to
        // believe the reminder is still set.
        #expect(await backend.scheduled.count == 1)
        #expect(await scheduler.currentAuthorization() == .denied)
        #expect(outcome.scheduled.isEmpty)
        guard case .notPermitted(.denied) = try #require(outcome.unscheduled.first).reason else {
            Issue.record("a revoked permission should be reported as such")
            return
        }
    }

    @Test("A reminder the system refuses is reported, never silently dropped")
    func refusalIsReported() async throws {
        let backend = BackendSpy(authorization: .allowed)
        await backend.setRefusedFolders(["Desktop"])
        let scheduler = ReminderScheduler(backend: backend)

        let outcome = await scheduler.apply([reminder("Downloads"), reminder("Desktop")])

        #expect(outcome.scheduled.map(\.folderName) == ["Downloads"])
        #expect(!outcome.unscheduled.isEmpty)
        let left = try #require(outcome.unscheduled.first)
        #expect(left.reminder.folderName == "Desktop")
        guard case .refused = left.reason else {
            Issue.record("a refused reminder should carry the refusal")
            return
        }
    }

    @Test("More reminders than the system will hold: the soonest ones win")
    func capsAtTheSchedulingBudget() async throws {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        // A fixed calendar in a zone with no daylight saving: the ordering this
        // test is about must not depend on where the suite is run.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let morning = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 8))
        )
        // One a minute from 09:00, and one an hour later that cannot fit.
        let soon = (0 ..< ReminderScheduler.schedulingBudget).map {
            reminder("Folder \($0)", hour: 9, minute: $0)
        }
        let latest = reminder("Latest", hour: 10, minute: 0)

        let outcome = await scheduler.apply(
            soon.shuffled() + [latest],
            now: morning,
            calendar: calendar
        )

        #expect(await backend.scheduled.first?.count == ReminderScheduler.schedulingBudget)
        #expect(outcome.scheduled.count == ReminderScheduler.schedulingBudget)
        #expect(!outcome.scheduled.contains { $0.folderName == "Latest" })
        #expect(outcome.unscheduled.map(\.reminder.folderName) == ["Latest"])
        guard case .overBudget = try #require(outcome.unscheduled.first).reason else {
            Issue.record("the reminder left out should say the budget is why")
            return
        }
    }

    @Test("Nothing is wrong when every reminder is registered")
    func noProblemWhenAllScheduled() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.apply([reminder("Downloads")])

        #expect(await scheduler.currentHint() == nil)
    }

    @Test("A reminder the system refused is explained, not left to look unwanted")
    func aRefusalIsExplained() async {
        let backend = BackendSpy(authorization: .allowed)
        await backend.setRefusedFolders(["Downloads"])
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.apply([reminder("Downloads")])

        // The outcome used to be handed back and dropped on the floor, so a
        // reminder the centre refused was silent in exactly the way one nobody
        // asked for is.
        let problem = await scheduler.currentHint()
        #expect(problem != nil)
        #expect(problem?.isEmpty == false)
    }

    @Test("Reminders left out to stay inside the budget say so")
    func overBudgetIsExplained() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        let wanted = (0 ... ReminderScheduler.schedulingBudget).map { reminder("Folder \($0)") }

        await scheduler.apply(wanted)

        #expect(await scheduler.currentHint() != nil)
    }

    @Test("Missing permission outranks every other complaint, because it causes them")
    func permissionOutranksTheRest() async {
        let backend = BackendSpy(authorization: .denied)
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.apply([reminder("Downloads")])

        #expect(await scheduler.currentHint() == ReminderAuthorization.denied.remediation)
    }

    @Test("Turning the last reminder off clears the complaint with it")
    func theProblemClearsWithTheReminders() async {
        let backend = BackendSpy(authorization: .allowed)
        await backend.setRefusedFolders(["Downloads"])
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.apply([reminder("Downloads")])
        #expect(await scheduler.currentHint() != nil)

        await scheduler.apply([])

        #expect(await scheduler.currentHint() == nil)
    }

    @Test("Permission given in System Settings takes down the complaint about it")
    func permissionGivenClearsItsComplaint() async {
        let backend = BackendSpy(authorization: .denied)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.apply([reminder("Downloads")])
        #expect(await !scheduler.awaitsPermissionNowGiven)

        await backend.setAuthorization(.allowed)
        await scheduler.refreshAuthorization()

        // Still said "not permitted" beside a switch that now allowed it.
        #expect(await scheduler.currentHint() == nil)
        // And the reminders it left out are worth setting up now.
        #expect(await scheduler.awaitsPermissionNowGiven)

        await scheduler.apply([reminder("Downloads")])
        #expect(await !scheduler.awaitsPermissionNowGiven)
        #expect(await backend.scheduled.last?.map(\.folderName) == ["Downloads"])
    }

    @Test("Permission given clears only its own complaint, not a refusal beside it")
    func permissionGivenKeepsOtherComplaints() async {
        let backend = BackendSpy(authorization: .allowed)
        await backend.setRefusedFolders(["Downloads"])
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.apply([reminder("Downloads")])

        await scheduler.refreshAuthorization()

        // A refusal is not about permission, so permission does not excuse it.
        #expect(await scheduler.currentHint() != nil)
        #expect(await !scheduler.awaitsPermissionNowGiven)
    }

    @Test("Permission still withheld keeps saying so, and asks for nothing to be redone")
    func permissionStillWithheld() async {
        let backend = BackendSpy(authorization: .denied)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.apply([reminder("Downloads")])

        await scheduler.refreshAuthorization()

        #expect(await scheduler.currentHint() == ReminderAuthorization.denied.remediation)
        #expect(await !scheduler.awaitsPermissionNowGiven)
    }

    @Test("Only a reminder left out for want of permission counts as one")
    func onlyPermissionIsPermission() {
        #expect(UnscheduledReminder.Reason.notPermitted(.denied).isPermission)
        #expect(!UnscheduledReminder.Reason.overBudget.isPermission)
        #expect(!UnscheduledReminder.Reason.refused(CentreRefusal.refused).isPermission)
    }

    @Test("Every reason a reminder is not registered has something to say")
    func everyReasonExplainsItself() {
        let reminder = reminder("Downloads")
        let reasons: [UnscheduledReminder.Reason] = [
            .notPermitted(.denied),
            .overBudget,
            .refused(CentreRefusal.refused)
        ]

        for reason in reasons {
            let explanation = UnscheduledReminder(reminder: reminder, reason: reason).reason
                .explanation
            #expect(explanation?.isEmpty == false)
            // Never the system's own words: they name nothing the person can
            // act on, and the log already keeps them.
            #expect(explanation?.contains("CentreRefusal") != true)
        }
    }

    @Test("The budget stays clear of the 64 pending requests the system allows")
    func budgetIsUnderTheSystemLimit() {
        #expect(ReminderScheduler.schedulingBudget < 64)
    }

    @Test("Reminders that are switched off are not registered")
    func ignoresDisabledSchedules() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.refreshAuthorization()

        let outcome = await scheduler.apply([reminder("Downloads", enabled: false)])

        #expect(await backend.scheduled.isEmpty)
        #expect(await backend.cancelCount == 1)
        // Nothing was wanted, so nothing is missing.
        #expect(outcome.unscheduled.isEmpty)
    }

    @Test("Turning the last reminder off clears what was registered")
    func clearsWhenNothingWanted() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.apply([])

        #expect(await backend.cancelCount == 1)
        #expect(await backend.scheduled.isEmpty)
    }

    @Test("Already-granted permission is not asked for again")
    func doesNotRepeatThePrompt() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.refreshAuthorization()

        await scheduler.apply([reminder("Downloads")])
        await scheduler.apply([reminder("Desktop")])

        #expect(await backend.requestCount == 0)
        #expect(await backend.scheduled.count == 2)
    }

    @Test("A folder's reminder replaces its own, rather than stacking up")
    func identifiersAreStablePerFolder() {
        let id = FolderID()
        let first = Reminder(folderID: id, folderName: "Downloads", schedule: TidySchedule(isEnabled: true))
        let second = Reminder(folderID: id, folderName: "Downloads (renamed)", schedule: TidySchedule(isEnabled: true))

        #expect(first.requestIdentifier == second.requestIdentifier)
    }

    @Test("The reminder says plainly that nothing has been moved")
    func reminderWording() {
        let reminder = reminder("Downloads")

        #expect(reminder.title == "Downloads could use sorting")
        #expect(reminder.body.contains("Nothing has been moved"))
    }

    @Test("Cancelling clears everything")
    func cancelAll() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.cancelAll()

        #expect(await backend.cancelCount == 1)
    }
}

@Suite("What the notification centre is actually given")
struct UserNotificationBackendTests {
    @Test("The app recognises its own notifications, and only its own")
    func recognisesItsOwnNotifications() {
        let due = reminder("Downloads")

        // The name a reminder is filed under and the name clearing looks it up
        // by have to agree; this is the one place that can be checked.
        #expect(Reminder.isOurs(due.requestIdentifier))
        #expect(due.requestIdentifier.hasPrefix(Reminder.identifierPrefix))
        #expect(!Reminder.isOurs("com.apple.reminders.something-else"))
        #expect(!Reminder.isOurs(""))
    }

    @Test("A reminder is filed under its folder's own identifier")
    func requestIsFiledUnderTheFolder() throws {
        let due = reminder("Downloads")

        let request = UserNotificationBackend.request(for: due)

        #expect(request.identifier == due.requestIdentifier)
        #expect(
            request.content.userInfo[UserNotificationBackend.folderIdentifierKey] as? String
                == due.folderID.rawValue.uuidString
        )
    }

    /// Spec 03 §5.1 asks for a notification carrying `[Preview]`. Without the
    /// category on the content, the request is delivered as a plain banner and
    /// the button the spec names never appears.
    @Test("The reminder is filed under the category that gives it a Preview button")
    func requestCarriesTheCategory() {
        let request = UserNotificationBackend.request(for: reminder("Downloads"))

        #expect(request.content.categoryIdentifier == UserNotificationBackend.categoryIdentifier)
    }

    @Test("The reminder makes a sound, since a silent reminder reminds nobody")
    func requestMakesASound() {
        // The authorisation request asks for sound; a notification that never
        // sets one asks the user to grant something the app then never uses.
        #expect(UserNotificationBackend.request(for: reminder("Downloads")).content.sound == .default)
    }

    @Test("The reminder says which folder, and what has not happened")
    func requestCarriesTheWording() {
        let content = UserNotificationBackend.request(for: reminder("Downloads")).content

        #expect(content.title == "Downloads could use sorting")
        #expect(content.body.contains("Nothing has been moved"))
    }

    @Test("The trigger repeats at the time the schedule asks for")
    func requestRepeatsOnSchedule() throws {
        let request = UserNotificationBackend.request(for: reminder("Downloads", hour: 9, minute: 30))

        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.repeats)
        #expect(trigger.dateComponents.hour == 9)
        #expect(trigger.dateComponents.minute == 30)
    }

    @Test("A weekly reminder is filed for its weekday, and a daily one for every day")
    func weekdayOnlyWhenWeekly() throws {
        let weekly = UserNotificationBackend.request(for: reminder("Downloads", weekday: 2))
        let daily = UserNotificationBackend.request(for: reminder("Desktop"))

        #expect(try #require(weekly.trigger as? UNCalendarNotificationTrigger).dateComponents.weekday == 2)
        #expect(try #require(daily.trigger as? UNCalendarNotificationTrigger).dateComponents.weekday == nil)
    }

    @Test(
        "A weekday no week has is filed as the nearest one that does",
        arguments: [(0, 1), (-3, 1), (8, 7), (99, 7)]
    )
    func impossibleWeekdayIsClamped(stored: Int, filed: Int) throws {
        let request = UserNotificationBackend.request(for: reminder("Downloads", weekday: stored))

        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.dateComponents.weekday == filed)
    }

    /// No zone, no calendar and no date: a trigger that names only the time of
    /// day floats with the Mac's clock, so "17:00" stays 17:00 across daylight
    /// saving and after the Mac has travelled.
    @Test(
        "The trigger names only the time of day, so it keeps to the Mac's own clock",
        arguments: [(0, 0), (17, 0), (23, 59)]
    )
    func triggerFloatsWithTheClock(hour: Int, minute: Int) throws {
        let request = UserNotificationBackend.request(for: reminder("Downloads", hour: hour, minute: minute))

        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        let components = trigger.dateComponents
        #expect(components.timeZone == nil)
        #expect(components.calendar == nil)
        #expect(components.year == nil && components.month == nil && components.day == nil)
        #expect(components.hour == hour && components.minute == minute)
        #expect(trigger.nextTriggerDate() != nil)
    }

    @Test("A folder name that looks like a format is shown exactly as it is written")
    func folderNameIsNotAFormat() {
        let content = UserNotificationBackend.request(for: reminder("100% %@ %d {0}")).content

        #expect(content.title == "100% %@ %d {0} could use sorting")
    }

    @Test("Two folders with the same name keep separate reminders")
    func sameNameDifferentFolder() {
        let first = UserNotificationBackend.request(for: reminder("Downloads"))
        let second = UserNotificationBackend.request(for: reminder("Downloads"))

        #expect(first.identifier != second.identifier)
    }

    @Test("Neither the reminder category nor another spelling of the prefix is taken for a reminder")
    func onlyTheExactPrefixIsOurs() {
        #expect(!Reminder.isOurs(UserNotificationBackend.categoryIdentifier))
        #expect(!Reminder.isOurs(Reminder.identifierPrefix.uppercased() + UUID().uuidString))
        #expect(!Reminder.isOurs("x." + reminder("Downloads").requestIdentifier))
    }
}

@Suite("Which reminders come round soonest")
struct ReminderOrderTests {
    @Test("A time already gone today comes round tomorrow, after one still to come tonight")
    func pastTimeWaitsForTomorrow() throws {
        let utc = try calendar(in: "UTC")
        let gone = reminder("Gone", hour: 17, minute: 0)
        let tonight = reminder("Tonight", hour: 18, minute: 0)

        let ordered = ReminderScheduler.soonestFirst(
            [gone, tonight],
            from: try moment(utc, 2026, 3, 4, 17, 30),
            calendar: utc
        )

        #expect(ordered.map(\.folderName) == ["Tonight", "Gone"])
    }

    @Test("A weekly reminder is placed by the day it next falls on, not by its time alone")
    func weeklyByItsDay() throws {
        let utc = try calendar(in: "UTC")
        // 2026-03-04 is a Wednesday; weekdays count from Sunday as 1.
        let monday = reminder("Monday", weekday: 2, hour: 9)
        let wednesday = reminder("Wednesday", weekday: 4, hour: 21)
        let daily = reminder("Daily", hour: 20)

        let ordered = ReminderScheduler.soonestFirst(
            [monday, wednesday, daily],
            from: try moment(utc, 2026, 3, 4, 8),
            calendar: utc
        )

        #expect(ordered.map(\.folderName) == ["Daily", "Wednesday", "Monday"])
    }

    @Test("Soonest is judged by the Mac's own clock, not by UTC's")
    func judgedInTheCalendarsZone() throws {
        let utc = try calendar(in: "UTC")
        let auckland = try calendar(in: "Pacific/Auckland")
        // 20:00 in UTC is 09:00 the next morning in Auckland.
        let now = try moment(utc, 2026, 3, 4, 20)
        let morning = reminder("Morning", hour: 10)
        let evening = reminder("Evening", hour: 21)

        #expect(
            ReminderScheduler.soonestFirst([morning, evening], from: now, calendar: utc)
                .map(\.folderName) == ["Evening", "Morning"]
        )
        #expect(
            ReminderScheduler.soonestFirst([morning, evening], from: now, calendar: auckland)
                .map(\.folderName) == ["Morning", "Evening"]
        )
    }

    /// Warsaw's clocks jump from 02:00 to 03:00 on 29 March 2026, so 02:30
    /// never happens that night. It still comes round that night, at the first
    /// minute that does exist, rather than being pushed back a day.
    @Test("A reminder set for the hour the clocks skip is still due that night")
    func skippedHourStaysDue() throws {
        let warsaw = try calendar(in: "Europe/Warsaw")
        let skipped = reminder("Skipped", hour: 2, minute: 30)
        let after = reminder("After", hour: 3, minute: 15)

        let ordered = ReminderScheduler.soonestFirst(
            [after, skipped],
            from: try moment(warsaw, 2026, 3, 29, 1),
            calendar: warsaw
        )

        #expect(ordered.map(\.folderName) == ["Skipped", "After"])
    }

    @Test("Reminders due at the same moment register the same way, whatever order they arrive in")
    func tiesAreStable() throws {
        let utc = try calendar(in: "UTC")
        let now = try moment(utc, 2026, 3, 4, 8)
        let same = (0 ..< 12).map { reminder("Folder \($0)", hour: 9) }

        let first = ReminderScheduler.soonestFirst(same, from: now, calendar: utc)
        let second = ReminderScheduler.soonestFirst(Array(same.reversed()), from: now, calendar: utc)

        #expect(first.map(\.requestIdentifier) == second.map(\.requestIdentifier))
        #expect(first.map(\.requestIdentifier) == same.map(\.requestIdentifier).sorted())
    }

    @Test("A reminder that never comes round goes after every one that does")
    func neverComesLast() throws {
        let utc = try calendar(in: "UTC")
        let off = reminder("Off", enabled: false, hour: 0)
        let late = reminder("Late", weekday: 3, hour: 23, minute: 59)

        let ordered = ReminderScheduler.soonestFirst(
            [off, late],
            from: try moment(utc, 2026, 3, 4, 8),
            calendar: utc
        )

        #expect(ordered.map(\.folderName) == ["Late", "Off"])
    }
}

@Suite("Keeping the system's reminders in step with the settings")
struct ReminderApplyTests {
    @Test("Switched-off reminders are neither registered, listed as missing, nor counted against the budget")
    func switchedOffDoNotCount() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        let on = (0 ..< ReminderScheduler.schedulingBudget).map { reminder("On \($0)") }
        let off = (0 ..< 5).map { reminder("Off \($0)", enabled: false) }

        let outcome = await scheduler.apply(off + on)

        #expect(await backend.scheduled.first?.count == ReminderScheduler.schedulingBudget)
        #expect(outcome.scheduled.count == ReminderScheduler.schedulingBudget)
        #expect(outcome.unscheduled.isEmpty)
    }

    @Test("Exactly as many reminders as the budget allows are all registered, with nothing to say")
    func exactlyTheBudget() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)

        let outcome = await scheduler.apply(
            (0 ..< ReminderScheduler.schedulingBudget).map { reminder("Folder \($0)") }
        )

        #expect(outcome.scheduled.count == ReminderScheduler.schedulingBudget)
        #expect(outcome.unscheduled.isEmpty)
        #expect(await scheduler.currentHint() == nil)
    }

    @Test("Far more folders than the budget: the rest are named, in the order they would have come round")
    func manyFoldersOverBudget() async throws {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        let utc = try calendar(in: "UTC")
        // One every minute from 09:00, a hundred and fifty of them.
        let wanted = (0 ..< 150).map { reminder("Folder \($0)", hour: 9 + $0 / 60, minute: $0 % 60) }

        let outcome = await scheduler.apply(
            wanted.shuffled(),
            now: try moment(utc, 2026, 3, 4, 8),
            calendar: utc
        )

        let budget = ReminderScheduler.schedulingBudget
        #expect(await backend.scheduled.first?.map(\.folderName) == wanted.prefix(budget).map(\.folderName))
        #expect(outcome.unscheduled.map(\.reminder.folderName) == wanted.dropFirst(budget).map(\.folderName))
        #expect(outcome.unscheduled.allSatisfy {
            if case .overBudget = $0.reason { true } else { false }
        })
    }

    @Test("When reminders tie at the edge of the budget, the same one is left out every time")
    func sameOneLeftOut() async throws {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        let utc = try calendar(in: "UTC")
        let now = try moment(utc, 2026, 3, 4, 8)
        let tied = (0 ... ReminderScheduler.schedulingBudget).map { reminder("Folder \($0)", hour: 9) }

        let first = await scheduler.apply(tied.shuffled(), now: now, calendar: utc)
        let second = await scheduler.apply(tied.shuffled(), now: now, calendar: utc)

        let leftOut = try #require(first.unscheduled.first).reminder.requestIdentifier
        #expect(second.unscheduled.map(\.reminder.requestIdentifier) == [leftOut])
        #expect(leftOut == tied.map(\.requestIdentifier).max())
    }

    @Test("Applying again replaces what was registered rather than adding to it")
    func reapplyingReplaces() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        let downloads = reminder("Downloads")
        let desktop = reminder("Desktop", hour: 18)

        await scheduler.apply([downloads, desktop])
        let outcome = await scheduler.apply([desktop])

        #expect(await backend.scheduled.last == [desktop])
        #expect(outcome.scheduled == [desktop])
        #expect(await scheduler.lastOutcome.scheduled == [desktop])
    }

    @Test(
        "Nothing is registered unless permission is actually given",
        arguments: [ReminderAuthorization.denied, .notDetermined]
    )
    func nothingWithoutPermission(answer: ReminderAuthorization) async {
        let backend = BackendSpy()
        await backend.setGrant(answer)
        let scheduler = ReminderScheduler(backend: backend)
        let wanted = [reminder("Downloads"), reminder("Desktop")]

        let outcome = await scheduler.apply(wanted)

        #expect(await backend.scheduled.isEmpty)
        #expect(await backend.cancelCount == 1)
        #expect(outcome.scheduled.isEmpty)
        #expect(outcome.unscheduled.map(\.reminder) == wanted)
        #expect(outcome.unscheduled.allSatisfy {
            if case .notPermitted(answer) = $0.reason { true } else { false }
        })
    }

    @Test("A refusal is not asked about a second time")
    func refusalIsNotReasked() async {
        let backend = BackendSpy()
        await backend.setGrant(.denied)
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.apply([reminder("Downloads")])
        await scheduler.apply([reminder("Downloads")])

        #expect(await backend.requestCount == 1)
    }

    @Test("Permission given back in System Settings is noticed on the next apply, without a prompt")
    func restoredPermissionIsNoticed() async {
        let backend = BackendSpy(authorization: .denied)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.apply([reminder("Downloads")])
        #expect(await scheduler.currentHint() == ReminderAuthorization.denied.remediation)

        await backend.setAuthorization(.allowed)
        let outcome = await scheduler.apply([reminder("Downloads")])

        #expect(outcome.scheduled.count == 1)
        #expect(await backend.requestCount == 0)
        #expect(await scheduler.currentHint() == nil)
    }

    @Test("Turning every reminder off never puts a prompt in front of anyone")
    func switchingOffDoesNotPrompt() async {
        let backend = BackendSpy(authorization: .notDetermined)
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.apply([reminder("Downloads", enabled: false)])

        #expect(await backend.requestCount == 0)
        #expect(await backend.cancelCount == 1)
    }

    @Test(
        "A decided permission is reported as it stands, without asking",
        arguments: [ReminderAuthorization.allowed, .denied]
    )
    func decidedPermissionIsNotAskedAgain(decided: ReminderAuthorization) async {
        let backend = BackendSpy(authorization: decided)
        let scheduler = ReminderScheduler(backend: backend)

        #expect(await scheduler.requestAuthorizationIfNeeded() == decided)
        #expect(await backend.requestCount == 0)
    }

    @Test("Cancelling clears the complaint along with the reminders")
    func cancellingClearsTheComplaint() async {
        let backend = BackendSpy(authorization: .allowed)
        await backend.setRefusedFolders(["Downloads"])
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.apply([reminder("Downloads")])
        #expect(await scheduler.currentHint() != nil)

        await scheduler.cancelAll()

        #expect(await scheduler.currentHint() == nil)
        #expect(await scheduler.lastOutcome.unscheduled.isEmpty)
    }

    @Test("A refusal and the budget are both reported when both happen")
    func refusalAndBudgetTogether() async throws {
        let backend = BackendSpy(authorization: .allowed)
        await backend.setRefusedFolders(["Folder 0"])
        let scheduler = ReminderScheduler(backend: backend)
        let utc = try calendar(in: "UTC")
        let wanted = (0 ..< ReminderScheduler.schedulingBudget).map { reminder("Folder \($0)", hour: 9) }
            + [reminder("Latest", hour: 10)]

        let outcome = await scheduler.apply(wanted, now: try moment(utc, 2026, 3, 4, 8), calendar: utc)

        #expect(outcome.scheduled.count == ReminderScheduler.schedulingBudget - 1)
        #expect(outcome.unscheduled.map(\.reminder.folderName).sorted() == ["Folder 0", "Latest"])
        #expect(outcome.unscheduled.contains {
            if case .refused = $0.reason { $0.reminder.folderName == "Folder 0" } else { false }
        })
        #expect(outcome.unscheduled.contains {
            if case .overBudget = $0.reason { $0.reminder.folderName == "Latest" } else { false }
        })
    }
}


/// The pre-prompt spec 03 §5.1 asks for: a one-line explanation in front of the
/// system's permission prompt, said while the user is deciding to flip the
/// switch rather than in a dialog of the app's own.
@Suite("Saying what macOS is about to ask")
struct ReminderPrePromptTests {
    @Test("Permission not yet asked for is explained before it is asked for")
    func undecidedPermissionIsExplained() {
        let sentence = ReminderAuthorization.notDetermined.prePrompt
        #expect(sentence != nil)
        // It describes what is coming, not something to go and do — that is
        // what `remediation` is for, and it is deliberately silent here.
        #expect(ReminderAuthorization.notDetermined.remediation == nil)
    }

    @Test("A decided permission has nothing to forewarn about")
    func decidedPermissionSaysNothing() {
        #expect(ReminderAuthorization.allowed.prePrompt == nil)
        #expect(ReminderAuthorization.denied.prePrompt == nil)
    }

    @Test("The hint carries the pre-prompt until permission has been decided")
    func hintCarriesThePrePrompt() async {
        let backend = BackendSpy(authorization: .notDetermined)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.refreshAuthorization()

        #expect(await scheduler.currentHint() == ReminderAuthorization.notDetermined.prePrompt)
    }

    /// Once permission is granted the sentence has done its job and stops being
    /// said — a standing note about a prompt that already happened is noise.
    @Test("A granted permission leaves nothing to say")
    func grantedPermissionSaysNothing() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.refreshAuthorization()

        #expect(await scheduler.currentHint() == nil)
    }

    /// A refusal outranks it: there is no prompt coming, there is something to
    /// go and do.
    @Test("A refusal is said instead, not as well")
    func refusalOutranksThePrePrompt() async {
        let backend = BackendSpy(authorization: .denied)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.refreshAuthorization()

        #expect(await scheduler.currentHint() == ReminderAuthorization.denied.remediation)
    }
}
