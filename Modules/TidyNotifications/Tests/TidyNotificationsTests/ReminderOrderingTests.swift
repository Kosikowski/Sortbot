import Foundation
import Testing
import TidyDomain
@testable import TidyNotifications

/// A notification centre whose permission prompt waits for the test to answer
/// it, which is how long a real one waits for a person.
private actor PromptingBackend: ReminderBackend {
    private var authorization: ReminderAuthorization = .notDetermined
    private var prompt: CheckedContinuation<Void, Never>?
    private var promptShown: [CheckedContinuation<Void, Never>] = []
    private(set) var registered: [String: Reminder] = [:]
    private(set) var withdrawals = 0
    private(set) var cancellations = 0

    func currentAuthorization() async -> ReminderAuthorization { authorization }

    func requestAuthorization() async -> ReminderAuthorization {
        await withCheckedContinuation { continuation in
            prompt = continuation
            for waiter in promptShown { waiter.resume() }
            promptShown = []
        }
        authorization = .allowed
        return authorization
    }

    /// Returns once the prompt is on screen.
    func untilPromptShown() async {
        guard prompt == nil else { return }
        await withCheckedContinuation { promptShown.append($0) }
    }

    func answerPrompt() {
        prompt?.resume()
        prompt = nil
    }

    func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
        registered = Dictionary(uniqueKeysWithValues: reminders.map { ($0.requestIdentifier, $0) })
        return ReminderSchedulingOutcome(scheduled: reminders)
    }

    func cancelAll() async {
        cancellations += 1
        registered = [:]
    }

    func withdrawPending() async {
        withdrawals += 1
        registered = [:]
    }
}

/// Settings the test changes while the scheduler is busy.
private actor Settings {
    var reminders: [Reminder]

    init(_ reminders: [Reminder]) { self.reminders = reminders }

    func set(_ reminders: [Reminder]) { self.reminders = reminders }
}

private func reminder(_ name: String) -> Reminder {
    Reminder(folderID: FolderID(), folderName: name, schedule: TidySchedule(isEnabled: true))
}

@Suite("ReminderScheduler — changes applied in the order they were made", .timeLimit(.minutes(1)))
struct ReminderOrderingTests {
    /// The bug: the first apply waited on the permission prompt; meanwhile the
    /// folder was forgotten and a second apply cleared everything; then the
    /// prompt was answered and the first went on to register the forgotten
    /// folder's reminder, which then fired every week for nothing.
    @Test("A folder forgotten while the permission prompt is up is not reminded about afterwards")
    func forgottenDuringThePromptStaysForgotten() async {
        let backend = PromptingBackend()
        let scheduler = ReminderScheduler(backend: backend)
        let downloads = reminder("Downloads")
        let settings = Settings([downloads])

        let first = Task { await scheduler.apply(reading: { await settings.reminders }) }
        await backend.untilPromptShown()

        await settings.set([])
        let second = Task { await scheduler.apply(reading: { await settings.reminders }) }

        await backend.answerPrompt()
        _ = await first.value
        _ = await second.value

        #expect(await backend.registered.isEmpty)
    }

    @Test("A change queued behind another reads the settings as they are when its turn comes")
    func queuedChangesReadLate() async {
        let backend = PromptingBackend()
        let scheduler = ReminderScheduler(backend: backend)
        let downloads = reminder("Downloads")
        let desktop = reminder("Desktop")
        let settings = Settings([downloads])

        let first = Task { await scheduler.apply(reading: { await settings.reminders }) }
        await backend.untilPromptShown()
        let second = Task { await scheduler.apply(reading: { await settings.reminders }) }
        await settings.set([downloads, desktop])

        await backend.answerPrompt()
        _ = await first.value
        let outcome = await second.value

        #expect(Set(outcome.scheduled.map(\.folderName)) == ["Downloads", "Desktop"])
        #expect(Set(await backend.registered.values.map(\.folderName)) == ["Downloads", "Desktop"])
    }

    @Test("Settling waits for the change in flight, permission prompt and all")
    func settledWaitsForThePrompt() async {
        let backend = PromptingBackend()
        let scheduler = ReminderScheduler(backend: backend)
        let applying = Task { await scheduler.apply([reminder("Downloads")]) }
        await backend.untilPromptShown()

        let settled = Task {
            await scheduler.settled()
            return await scheduler.currentAuthorization()
        }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await scheduler.currentAuthorization() == .notDetermined)

        await backend.answerPrompt()
        _ = await applying.value

        #expect(await settled.value == .allowed)
    }

    @Test("Settling with nothing in flight returns at once")
    func settledWithNothingToWaitFor() async {
        let scheduler = ReminderScheduler(backend: PromptingBackend())

        await scheduler.settled()
    }

    // MARK: Quitting

    @Test("Quitting takes the reminders still to come away")
    func quittingWithdrawsPending() async {
        let backend = PromptingBackend()
        let scheduler = ReminderScheduler(backend: backend)
        let applying = Task { await scheduler.apply([reminder("Downloads")]) }
        await backend.untilPromptShown()
        await backend.answerPrompt()
        _ = await applying.value
        #expect(await backend.registered.count == 1)

        await scheduler.withdrawPending()

        #expect(await backend.registered.isEmpty)
        #expect(await backend.withdrawals == 1)
        // Withdrawn, not cancelled: what was delivered stays to be read.
        #expect(await backend.cancellations == 0)
    }

    /// The app is on its way out; a reminder registered now would outlive it.
    @Test("Nothing is registered once the reminders have been withdrawn for quitting")
    func nothingRegistersAfterWithdrawal() async {
        let backend = PromptingBackend()
        let scheduler = ReminderScheduler(backend: backend)

        await scheduler.withdrawPending()
        let outcome = await scheduler.apply([reminder("Downloads")])

        #expect(outcome.scheduled.isEmpty)
        #expect(await backend.registered.isEmpty)
    }

    /// Quit asks for this, and a permission prompt nobody is answering must
    /// not hold the app open.
    @Test("Quitting does not wait on a permission prompt, and the apply behind it registers nothing")
    func withdrawalDoesNotWaitOnThePrompt() async {
        let backend = PromptingBackend()
        let scheduler = ReminderScheduler(backend: backend)
        let applying = Task { await scheduler.apply([reminder("Downloads")]) }
        await backend.untilPromptShown()

        await scheduler.withdrawPending()
        #expect(await backend.withdrawals == 1)

        await backend.answerPrompt()
        let outcome = await applying.value

        #expect(outcome.scheduled.isEmpty)
        #expect(await backend.registered.isEmpty)
    }

    @Test("Reminders registered by an apply that was part way through when they were withdrawn are taken away again")
    func registrationInFlightIsUndone() async {
        let backend = SlowRegistering()
        let scheduler = ReminderScheduler(backend: backend)
        let applying = Task { await scheduler.apply([reminder("Downloads")]) }
        await backend.untilRegistering()

        await scheduler.withdrawPending()
        await backend.finishRegistering()
        _ = await applying.value

        #expect(await backend.registered.isEmpty)
        #expect(await backend.withdrawals == 2)
    }
}

/// Registers only when told to, so a withdrawal can land part way through.
private actor SlowRegistering: ReminderBackend {
    private(set) var registered: [String] = []
    private(set) var withdrawals = 0
    private var registering: CheckedContinuation<Void, Never>?
    private var started: [CheckedContinuation<Void, Never>] = []
    private var isRegistering = false

    func currentAuthorization() async -> ReminderAuthorization { .allowed }
    func requestAuthorization() async -> ReminderAuthorization { .allowed }

    func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
        isRegistering = true
        for waiter in started { waiter.resume() }
        started = []
        await withCheckedContinuation { registering = $0 }
        registered = reminders.map(\.requestIdentifier)
        return ReminderSchedulingOutcome(scheduled: reminders)
    }

    func untilRegistering() async {
        guard !isRegistering else { return }
        await withCheckedContinuation { started.append($0) }
    }

    func finishRegistering() {
        registering?.resume()
        registering = nil
    }

    func cancelAll() async { registered = [] }

    func withdrawPending() async {
        withdrawals += 1
        registered = []
    }
}

@Suite("Which of the system's requests are taken away")
struct ReminderHousekeepingTests {
    private let downloads = reminder("Downloads")
    private let desktop = reminder("Desktop")

    /// The bug: every apply began by clearing everything, delivered reminders
    /// included — so one delivered while the Mac slept was gone by the time the
    /// app opened at login.
    @Test("A reminder of a folder that still has one is kept, delivered or pending")
    func wantedRemindersAreKept() {
        let held = [downloads.requestIdentifier, desktop.requestIdentifier]

        #expect(ReminderHousekeeping.stale(held, keeping: [downloads, desktop]).isEmpty)
    }

    @Test("A reminder of a folder no longer reminded about is taken away")
    func unwantedRemindersGo() {
        let held = [downloads.requestIdentifier, desktop.requestIdentifier]

        #expect(ReminderHousekeeping.stale(held, keeping: [downloads]) == [desktop.requestIdentifier])
        #expect(Set(ReminderHousekeeping.stale(held, keeping: [])) == Set(held))
    }

    @Test("Nothing that is not the app's own is ever taken away")
    func foreignRequestsAreLeftAlone() {
        let held = ["com.example.other", "sortbot.reminder", downloads.requestIdentifier]

        #expect(ReminderHousekeeping.stale(held, keeping: []) == [downloads.requestIdentifier])
    }

    @Test("A folder's reminder is kept whatever its schedule now says, since filing it again replaces it")
    func rescheduledReminderIsReplacedNotRemoved() {
        var moved = downloads.schedule
        moved.hour = 9
        let rescheduled = Reminder(folderID: downloads.folderID, folderName: "Downloads", schedule: moved)

        #expect(ReminderHousekeeping.stale([downloads.requestIdentifier], keeping: [rescheduled]).isEmpty)
    }
}

@Suite("ReminderScheduler — queued without waiting", .timeLimit(.minutes(1)))
struct ReminderEnqueueTests {
    /// The settings window's case: the write that switched a reminder on must
    /// not be held up while macOS waits for an answer to its prompt.
    @Test("Queuing a change returns before the permission prompt is answered, and settling waits for it")
    func enqueueReturnsAtOnce() async {
        let backend = PromptingBackend()
        let scheduler = ReminderScheduler(backend: backend)
        let downloads = reminder("Downloads")

        let queued = await scheduler.enqueue(reading: { [downloads] })
        await backend.untilPromptShown()
        #expect(await backend.registered.isEmpty)

        await backend.answerPrompt()
        await scheduler.settled()

        #expect(await backend.registered.count == 1)
        #expect(await queued.value.scheduled.map(\.folderName) == ["Downloads"])
    }

    @Test("A change queued behind another is applied after it")
    func queuedChangesKeepTheirOrder() async {
        let backend = PromptingBackend()
        let scheduler = ReminderScheduler(backend: backend)
        let settings = Settings([reminder("Downloads")])

        await scheduler.enqueue(reading: { await settings.reminders })
        await backend.untilPromptShown()
        await scheduler.enqueue(reading: { [] })
        await backend.answerPrompt()
        await scheduler.settled()

        #expect(await backend.registered.isEmpty)
    }
}
