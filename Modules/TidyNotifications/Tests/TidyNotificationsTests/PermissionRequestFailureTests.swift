import Foundation
import Testing
import TidyDomain
@testable import TidyNotifications

/// A notification centre whose permission request throws, as the real one
/// can, and which goes on saying the question is undecided — since nobody
/// was asked it.
private actor FailingRequestCentre: ReminderBackend {
    /// What the system reports on its own: undecided, until the person
    /// changes it in System Settings.
    private var current: ReminderAuthorization = .notDetermined
    /// What asking comes to, until told otherwise.
    private var answer: ReminderAuthorization = .requestFailed
    private(set) var requestCount = 0
    private(set) var scheduled: [[Reminder]] = []

    func currentAuthorization() async -> ReminderAuthorization { current }

    func requestAuthorization() async -> ReminderAuthorization {
        requestCount += 1
        if answer != .requestFailed { current = answer }
        return answer
    }

    func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
        scheduled.append(reminders)
        return ReminderSchedulingOutcome(scheduled: reminders)
    }

    func cancelAll() async {}
    func withdrawPending() async {}

    func answerRequests(with value: ReminderAuthorization) { answer = value }
    func setCurrent(_ value: ReminderAuthorization) { current = value }
}

private func reminder(_ name: String) -> Reminder {
    Reminder(
        folderID: FolderID(),
        folderName: name,
        schedule: TidySchedule(isEnabled: true, cadence: .daily, hour: 17, minute: 0)
    )
}

/// Asking for permission can fail without anyone having said no. It was
/// reported as a refusal, with advice to turn notifications on in System
/// Settings, where nothing had been turned off.
@Suite("Asking for permission to remind, when asking fails")
struct PermissionRequestFailureTests {
    @Test("A failed request is its own outcome: nothing can be reminded, and nothing is forewarned")
    func failedRequestIsItsOwnOutcome() throws {
        let failed = ReminderAuthorization.requestFailed
        let remediation = try #require(failed.remediation)

        #expect(!failed.canRemind)
        #expect(failed.prePrompt == nil)
        #expect(remediation != ReminderAuthorization.denied.remediation)
        #expect(!remediation.contains("System Settings"), "there is no setting that would help")
        #expect(remediation.contains("asks again"))
    }

    @Test("Reminders asked for when the request fails are not registered, and say why")
    func failedRequestRegistersNothing() async throws {
        let centre = FailingRequestCentre()
        let scheduler = ReminderScheduler(backend: centre)
        let wanted = [reminder("Downloads"), reminder("Desktop")]

        let outcome = await scheduler.apply(wanted)

        #expect(await centre.scheduled.isEmpty)
        #expect(outcome.unscheduled.map(\.reminder) == wanted)
        let reason = try #require(outcome.unscheduled.first?.reason)
        guard case .notPermitted(.requestFailed) = reason else {
            Issue.record("reported as \(reason)")
            return
        }
        #expect(reason.explanation == ReminderAuthorization.requestFailed.remediation)
        #expect(await scheduler.currentHint() == ReminderAuthorization.requestFailed.remediation)
    }

    /// The settings window refreshes before it asks for the hint, and the
    /// system, never having been asked, still says "not determined" — which
    /// put "macOS will ask permission…" where the failure should have been.
    @Test("A refresh that finds the question still undecided keeps the failure as the hint")
    func refreshKeepsTheFailure() async {
        let centre = FailingRequestCentre()
        let scheduler = ReminderScheduler(backend: centre)
        await scheduler.apply([reminder("Downloads")])

        await scheduler.refreshAuthorization()

        #expect(await scheduler.currentAuthorization() == .requestFailed)
        #expect(await scheduler.currentHint() == ReminderAuthorization.requestFailed.remediation)
    }

    @Test("Turning the reminder off and on again asks again, and an answer then is taken")
    func nextApplyAsksAgain() async {
        let centre = FailingRequestCentre()
        let scheduler = ReminderScheduler(backend: centre)
        await scheduler.apply([reminder("Downloads")])

        await centre.answerRequests(with: .allowed)
        let outcome = await scheduler.apply([reminder("Downloads")])

        #expect(await centre.requestCount == 2)
        #expect(outcome.scheduled.count == 1)
        #expect(await scheduler.currentHint() == nil)
    }

    @Test(
        "An answer given in System Settings meanwhile replaces the failure, without asking",
        arguments: [ReminderAuthorization.allowed, .denied]
    )
    func systemAnswerReplacesTheFailure(answer: ReminderAuthorization) async {
        let centre = FailingRequestCentre()
        let scheduler = ReminderScheduler(backend: centre)
        await scheduler.apply([reminder("Downloads")])

        await centre.setCurrent(answer)
        await scheduler.refreshAuthorization()

        #expect(await scheduler.currentAuthorization() == answer)
        #expect(await centre.requestCount == 1)
        // A refusal outranks what the last apply found; permission given waits
        // for the next apply to register the reminders, as it does after any
        // change made in System Settings.
        if answer == .denied {
            #expect(await scheduler.currentHint() == ReminderAuthorization.denied.remediation)
        }
    }
}
