internal import Foundation
public import TidyDomain

/// Whether the app may post reminders.
public enum ReminderAuthorization: Hashable, Sendable {
    case notDetermined
    case allowed
    case denied
    /// Asking failed: macOS threw rather than put the question to the person.
    ///
    /// Not a refusal. Nobody said no, and System Settings has no switch for
    /// it, so the advice that goes with `denied` would send the person to
    /// look for a setting that is not there. Never what the system reports
    /// on its own; only what asking can come to.
    case requestFailed

    public var canRemind: Bool { self == .allowed }

    /// What the user has to do, when anything is required of them.
    public var remediation: String? {
        switch self {
        case .denied:
            localised("Turn on notifications for Sortbot in System Settings › Notifications to be reminded.")
        case .requestFailed:
            localised(
                "macOS couldn't be asked whether Sortbot may notify you, so no reminder is set. Turning a reminder off and on again asks again."
            )
        case .notDetermined, .allowed:
            nil
        }
    }

    /// What to say *before* macOS asks.
    ///
    /// Spec 03 §5.1 asks for a one-line explanation in front of the permission
    /// prompt. It belongs under the switch rather than in a dialog of the app's
    /// own: someone reads it while deciding whether to flip the switch, which
    /// is before the system asks — whereas an app that puts up its own dialog
    /// first has not explained the prompt, it has added a second one.
    ///
    /// Separate from `remediation`, which is for things the user must *do*.
    /// Nothing is required here; the sentence exists so the system's prompt
    /// arrives expected rather than out of nowhere.
    public var prePrompt: String? {
        guard self == .notDetermined else { return nil }
        return localised(
            "macOS will ask permission to notify you the first time you set a reminder."
        )
    }
}

/// One folder's reminder.
public struct Reminder: Hashable, Sendable {
    /// Every request the app files is named with this in front, so it can find
    /// its own among whatever else the notification centre is holding — and so
    /// clearing them cannot reach a notification that belongs to somebody else.
    ///
    /// Shared rather than written out at each end: the name a reminder is filed
    /// under and the name it is looked up by have to be the same string, and two
    /// copies of a literal is how they stop being.
    static let identifierPrefix = "sortbot.reminder."

    public let folderID: FolderID
    public let folderName: String
    public let schedule: TidySchedule

    public init(folderID: FolderID, folderName: String, schedule: TidySchedule) {
        self.folderID = folderID
        self.folderName = folderName
        self.schedule = schedule
    }

    /// The identifier the system request is filed under, so re-registering
    /// replaces a folder's reminder rather than stacking another one.
    public var requestIdentifier: String {
        "\(Self.identifierPrefix)\(folderID.rawValue.uuidString)"
    }

    /// Whether a notification the system is holding is one of this app's.
    static func isOurs(_ requestIdentifier: String) -> Bool {
        requestIdentifier.hasPrefix(identifierPrefix)
    }

    public var title: String {
        localised("\(folderName) could use sorting")
    }

    /// Says plainly that nothing has happened yet — the reminder is an offer,
    /// not a report of work already done.
    public var body: String {
        localised("Open Sortbot to see what would move. Nothing has been moved.")
    }
}

/// A reminder the user asked for that is not registered, and why.
///
/// Carried back rather than dropped: a reminder that never fires looks exactly
/// like one that was never wanted, and only the caller is in a position to tell
/// the user which of the two happened.
public struct UnscheduledReminder: Sendable {
    public enum Reason: Sendable {
        /// The app may not post notifications at all.
        case notPermitted(ReminderAuthorization)
        /// Left out to stay inside the system's budget for pending requests.
        case overBudget
        /// The notification centre refused this one request.
        case refused(any Error)

        /// Whether it was left out because notifications are not allowed.
        public var isPermission: Bool {
            if case .notPermitted = self { return true }
            return false
        }

        /// What to tell the user. Never the underlying error's own words: a
        /// notification centre failure is a system fault whose text names
        /// nothing the person can act on, and the log already keeps it.
        public var explanation: String? {
            switch self {
            case let .notPermitted(authorization):
                authorization.remediation
            case .overBudget:
                localised(
                    "Too many folders have reminders. The ones due soonest are set; the rest are not."
                )
            case .refused:
                localised(
                    "macOS would not accept this reminder. Turning it off and on again asks for it afresh."
                )
            }
        }
    }

    public let reminder: Reminder
    public let reason: Reason

    public init(reminder: Reminder, reason: Reason) {
        self.reminder = reminder
        self.reason = reason
    }
}

/// What a scheduling attempt actually achieved.
///
/// Returned rather than thrown: one refused reminder says nothing about the
/// others, and a caller that cannot tell all of them from most of them has no
/// way to be honest with the person who asked for them.
public struct ReminderSchedulingOutcome: Sendable {
    /// The reminders now registered with the system.
    public let scheduled: [Reminder]
    /// Everything the user wanted that is not registered.
    public let unscheduled: [UnscheduledReminder]

    public init(scheduled: [Reminder] = [], unscheduled: [UnscheduledReminder] = []) {
        self.scheduled = scheduled
        self.unscheduled = unscheduled
    }
}

/// The system boundary, so the scheduling rules can be tested without asking a
/// real notification centre for permission.
public protocol ReminderBackend: Sendable {
    func currentAuthorization() async -> ReminderAuthorization
    func requestAuthorization() async -> ReminderAuthorization
    /// Registers exactly these, replacing whatever was registered before, and
    /// reports which of them the system actually took.
    ///
    /// A reminder of a folder that still has one is left in Notification
    /// Centre once delivered; only those of folders no longer reminded about
    /// are cleared from it.
    ///
    /// Given no more than `ReminderScheduler.schedulingBudget` of them: keeping
    /// inside the system's limit is the scheduler's job, since it is the one
    /// that knows which reminders come round soonest.
    func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome
    /// Removes every reminder this app filed, pending and delivered alike.
    func cancelAll() async
    /// Removes the reminders still to come, and leaves the ones already
    /// delivered where the user can see them.
    func withdrawPending() async
}

/// Which of the system's requests to take away when the wanted set changes.
///
/// Worked out here, apart from the notification centre, so what is kept and
/// what is cleared can be tested without one.
enum ReminderHousekeeping {
    /// The app's own requests that no wanted reminder accounts for.
    ///
    /// A delivered reminder of a folder that still has one is kept: it is the
    /// reminder the user has not got to yet, and clearing it on every launch
    /// or every edit of any folder's schedule took it away before they did.
    static func stale(_ identifiers: [String], keeping wanted: [Reminder]) -> [String] {
        let kept = Set(wanted.map(\.requestIdentifier))
        return identifiers.filter { Reminder.isOurs($0) && !kept.contains($0) }
    }
}

/// Keeps the system's scheduled reminders in step with the user's settings.
public actor ReminderScheduler {
    /// The most reminders one `apply` will register.
    ///
    /// `UNUserNotificationCenter` holds 64 pending requests per app and drops
    /// everything past that without saying so. Stopping short of the limit keeps
    /// the app on the right side of it and leaves room for anything else it may
    /// come to file. Someone watching more folders than this keeps the reminders
    /// that come round soonest; the outcome names the ones left out.
    public static let schedulingBudget = 60

    private let backend: any ReminderBackend
    private var authorization: ReminderAuthorization = .notDetermined

    /// The last change asked for, which the next waits behind.
    ///
    /// An `apply` suspends many times — for the permission check, for the
    /// prompt itself, which waits on the person, and for every request filed —
    /// and an actor lets the next call in at each one. Two applies a moment
    /// apart could finish in either order, and the older could register a
    /// reminder the newer had just taken away: a folder forgotten while the
    /// permission prompt was up went on being reminded about.
    private var tail: Task<Void, Never>?
    /// Set once the reminders still to come have been withdrawn for the app
    /// to quit; nothing registers after that.
    private var isWithdrawn = false

    /// What the last `apply` actually achieved.
    ///
    /// Kept rather than discarded, which is what the outcome type exists for: a
    /// reminder the system refused, or one left out to stay inside its budget,
    /// is silent in exactly the way one nobody asked for is — and the settings
    /// window is the only place that can tell the two apart for the user.
    public private(set) var lastOutcome = ReminderSchedulingOutcome()

    public init(backend: any ReminderBackend) {
        self.backend = backend
    }

    /// What the system last said about permission.
    ///
    /// The actor's only window onto a value that decides whether anything is
    /// registered at all, which is why it stays even though the settings window
    /// reads `currentHint()` instead.
    public func currentAuthorization() -> ReminderAuthorization {
        authorization
    }

    /// The one thing worth saying about the reminders as they currently stand.
    ///
    /// Permission first: without it nothing is registered at all, and every
    /// other complaint is downstream of that one. Then the prompt that has not
    /// happened yet, which is the only note here that is not a complaint — it
    /// is the pre-prompt spec 03 §5.1 asks for, and it stops being said the
    /// moment permission has been decided either way. Otherwise the first
    /// reminder that is not in place says why.
    public func currentHint() -> String? {
        if let remediation = authorization.remediation { return remediation }
        if let prePrompt = authorization.prePrompt { return prePrompt }
        // A reminder left out for want of permission says nothing once
        // permission has been given: it was still saying "not permitted"
        // after the person had allowed notifications in System Settings.
        return lastOutcome.unscheduled
            .filter { !$0.reason.isPermission || !authorization.canRemind }
            .compactMap(\.reason.explanation)
            .first
    }

    /// True when reminders were left out for want of permission that has
    /// since been given — in System Settings, behind the app's back — so they
    /// are worth registering again now rather than at the next edit.
    public var awaitsPermissionNowGiven: Bool {
        authorization.canRemind && lastOutcome.unscheduled.contains { $0.reason.isPermission }
    }

    public func refreshAuthorization() async {
        let current = await backend.currentAuthorization()
        // A failed request leaves the system saying "not determined", which
        // is true and would put the pre-prompt — "macOS will ask" — where the
        // failure should be. Kept until the system has an answer of its own.
        if authorization == .requestFailed, current == .notDetermined { return }
        authorization = current
    }

    /// Asks for permission only when a reminder is actually being set up, which
    /// is the moment the request makes sense to the person seeing it.
    ///
    /// Asked again after a request that failed, since nobody has answered
    /// yet: that is what turning a reminder off and on again is for.
    @discardableResult
    public func requestAuthorizationIfNeeded() async -> ReminderAuthorization {
        await refreshAuthorization()
        guard authorization == .notDetermined || authorization == .requestFailed else {
            return authorization
        }

        authorization = await backend.requestAuthorization()
        return authorization
    }

    /// Registers exactly the reminders that are switched on, replacing whatever
    /// was registered before, and reports what was achieved.
    @discardableResult
    public func apply(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
        await apply(reading: { reminders })
    }

    /// Registers exactly the reminders `source` names when this call's turn
    /// comes, and reports what was achieved.
    ///
    /// Calls are taken one at a time in the order they were made, and each
    /// reads what is wanted only once every earlier one has finished — so the
    /// last to finish read the settings last, whatever order its callers' tasks
    /// happened to run in.
    @discardableResult
    public func apply(reading source: @escaping @Sendable () async -> [Reminder]) async -> ReminderSchedulingOutcome {
        await enqueue(reading: source).value
    }

    /// Queues the same change and returns without waiting for it — which may
    /// mean waiting on the person answering the permission prompt.
    ///
    /// For a caller that must not be held up by that: the settings window
    /// writes each change behind the last, and a toggle whose write waited on
    /// the prompt held every later edit of the folder unsaved until it was
    /// answered. `settled()` waits for what was queued here.
    @discardableResult
    public func enqueue(
        reading source: @escaping @Sendable () async -> [Reminder]
    ) -> Task<ReminderSchedulingOutcome, Never> {
        enqueueTurn { scheduler in
            await scheduler.applyNow(await source(), now: .now)
        }
    }

    /// Takes the moment and the calendar to measure "soonest" against, so the
    /// ordering the budget depends on can be tested rather than left to whenever
    /// — and wherever — the suite happens to run.
    func apply(
        _ reminders: [Reminder],
        now: Date,
        calendar: Calendar = .current
    ) async -> ReminderSchedulingOutcome {
        await inTurn { scheduler in
            await scheduler.applyNow(reminders, now: now, calendar: calendar)
        }
    }

    /// Returns once every change asked for so far has finished — the moment
    /// `currentHint()` speaks for all of them, permission prompt included.
    public func settled() async {
        await tail?.value
    }

    /// Takes away the reminders still to come, for the app to quit.
    ///
    /// Quitting stops everything (spec 03 §4.8), and a reminder is the system's
    /// to deliver whether or not Sortbot is running: left registered, it went
    /// on arriving after the user had quit to make it stop. Delivered ones stay
    /// in Notification Centre. The next launch registers them again.
    ///
    /// Not queued behind the changes already asked for: one of them may be
    /// waiting on a permission prompt nobody is answering, and Quit must not
    /// wait on that. Nothing registers from this moment, and a change already
    /// part way through registering takes its reminders away again once it is
    /// done.
    public func withdrawPending() async {
        isWithdrawn = true
        await backend.withdrawPending()
        lastOutcome = ReminderSchedulingOutcome()
    }

    /// Runs `work` once every change asked for before it has finished.
    private func inTurn<T: Sendable>(
        _ work: @escaping @Sendable (isolated ReminderScheduler) async -> T
    ) async -> T {
        await enqueueTurn(work).value
    }

    /// Queues `work` behind every change asked for before it.
    private func enqueueTurn<T: Sendable>(
        _ work: @escaping @Sendable (isolated ReminderScheduler) async -> T
    ) -> Task<T, Never> {
        let previous = tail
        let turn = Task<T, Never> {
            await previous?.value
            return await work(self)
        }
        tail = Task { _ = await turn.value }
        return turn
    }

    private func applyNow(
        _ reminders: [Reminder],
        now: Date,
        calendar: Calendar = .current
    ) async -> ReminderSchedulingOutcome {
        // The app is quitting and its reminders have been taken away; one
        // registered now would outlive it.
        guard !isWithdrawn else { return lastOutcome }

        let wanted = reminders.filter(\.schedule.isEnabled)

        guard !wanted.isEmpty else {
            await backend.cancelAll()
            lastOutcome = ReminderSchedulingOutcome()
            return lastOutcome
        }

        // Asked afresh every time rather than trusted from last time: permission
        // withdrawn in System Settings is announced to nobody, and scheduling
        // against a stale "allowed" fails one request at a time down at the
        // system boundary, where nothing can say so.
        await requestAuthorizationIfNeeded()

        guard authorization.canRemind else {
            // Without permission there is nothing to register; the settings
            // window reports why rather than leaving a switch that does nothing.
            await backend.cancelAll()
            lastOutcome = ReminderSchedulingOutcome(
                unscheduled: wanted.map {
                    UnscheduledReminder(reminder: $0, reason: .notPermitted(authorization))
                }
            )
            return lastOutcome
        }

        // The prompt may have been up for as long as it took someone to answer
        // it, and the app may have started quitting meanwhile.
        guard !isWithdrawn else { return lastOutcome }

        let ordered = Self.soonestFirst(wanted, from: now, calendar: calendar)
        let outcome = await backend.replaceScheduled(Array(ordered.prefix(Self.schedulingBudget)))
        // Withdrawn while this was registering: what it registered goes too,
        // or it would outlive the app.
        if isWithdrawn {
            await backend.withdrawPending()
            return lastOutcome
        }
        let overBudget = ordered
            .dropFirst(Self.schedulingBudget)
            .map { UnscheduledReminder(reminder: $0, reason: .overBudget) }

        lastOutcome = ReminderSchedulingOutcome(
            scheduled: outcome.scheduled,
            unscheduled: outcome.unscheduled + overBudget
        )
        return lastOutcome
    }

    public func cancelAll() async {
        await inTurn { scheduler in
            await scheduler.cancelAllNow()
        }
    }

    private func cancelAllNow() async {
        await backend.cancelAll()
        lastOutcome = ReminderSchedulingOutcome()
    }

    /// Ordered by when each next comes round, so a budget that cannot hold them
    /// all keeps the reminders the user is due to see first. Ties break on the
    /// identifier, so the same set of folders always registers the same way.
    static func soonestFirst(
        _ reminders: [Reminder],
        from now: Date,
        calendar: Calendar = .current
    ) -> [Reminder] {
        reminders
            .map { ($0, $0.schedule.nextFireDate(after: now, calendar: calendar) ?? .distantFuture) }
            .sorted { ($0.1, $0.0.requestIdentifier) < ($1.1, $1.0.requestIdentifier) }
            .map(\.0)
    }
}
