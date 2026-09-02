import Foundation
import Testing
import TidyDomain
@testable import TidyNotifications

private actor BackendSpy: ReminderBackend {
    var authorization: ReminderAuthorization
    private(set) var requestCount = 0
    private(set) var scheduled: [[Reminder]] = []
    private(set) var cancelCount = 0
    /// What answering the permission prompt yields.
    var grantOnRequest: ReminderAuthorization = .allowed

    init(authorization: ReminderAuthorization = .notDetermined) {
        self.authorization = authorization
    }

    func currentAuthorization() async -> ReminderAuthorization { authorization }

    func requestAuthorization() async -> ReminderAuthorization {
        requestCount += 1
        authorization = grantOnRequest
        return authorization
    }

    func replaceScheduled(_ reminders: [Reminder]) async {
        scheduled.append(reminders)
    }

    func cancelAll() async {
        cancelCount += 1
    }

    func setGrant(_ value: ReminderAuthorization) { grantOnRequest = value }
}

private func reminder(_ name: String, enabled: Bool = true) -> Reminder {
    Reminder(
        folderID: FolderID(),
        folderName: name,
        schedule: TidySchedule(isEnabled: enabled, cadence: .daily, hour: 17, minute: 0)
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

        await scheduler.apply([reminder("Downloads")])

        #expect(await backend.requestCount == 1)
        #expect(await backend.scheduled.count == 1)
        #expect(await backend.scheduled.first?.map(\.folderName) == ["Downloads"])
    }

    @Test("A refused prompt registers nothing and says why")
    func refusedPermission() async {
        let backend = BackendSpy()
        await backend.setGrant(.denied)
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.apply([reminder("Downloads")])

        #expect(await backend.scheduled.isEmpty)
        #expect(await scheduler.currentAuthorization() == .denied)
        #expect(ReminderAuthorization.denied.remediation?.contains("System Settings") == true)
    }

    @Test("Reminders that are switched off are not registered")
    func ignoresDisabledSchedules() async {
        let backend = BackendSpy(authorization: .allowed)
        let scheduler = ReminderScheduler(backend: backend)
        await scheduler.refreshAuthorization()

        await scheduler.apply([reminder("Downloads", enabled: false)])

        #expect(await backend.scheduled.isEmpty)
        #expect(await backend.cancelCount == 1)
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
