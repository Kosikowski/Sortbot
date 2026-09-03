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

    func setGrant(_ value: ReminderAuthorization) { grantOnRequest = value }
    /// Stands in for the user changing their mind in System Settings.
    func setAuthorization(_ value: ReminderAuthorization) { authorization = value }
    func setRefusedFolders(_ names: Set<String>) { refusedFolders = names }
}

private func reminder(
    _ name: String,
    enabled: Bool = true,
    hour: Int = 17,
    minute: Int = 0
) -> Reminder {
    Reminder(
        folderID: FolderID(),
        folderName: name,
        schedule: TidySchedule(isEnabled: enabled, cadence: .daily, hour: hour, minute: minute)
    )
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

        #expect(reminder.title == "Downloads could use a tidy")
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

        #expect(content.title == "Downloads could use a tidy")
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
