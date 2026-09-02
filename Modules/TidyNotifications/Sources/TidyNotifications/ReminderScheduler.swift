internal import Foundation
public import TidyDomain

/// Whether the app may post reminders.
public enum ReminderAuthorization: Hashable, Sendable {
    case notDetermined
    case allowed
    case denied

    public var canRemind: Bool { self == .allowed }

    /// What the user has to do, when anything is required of them.
    public var remediation: String? {
        switch self {
        case .denied:
            localised("Turn on notifications for TidyFolder in System Settings › Notifications to be reminded.")
        case .notDetermined, .allowed:
            nil
        }
    }
}

/// One folder's reminder.
public struct Reminder: Hashable, Sendable {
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
        "tidyfolder.reminder.\(folderID.rawValue.uuidString)"
    }

    public var title: String {
        localised("\(folderName) could use a tidy")
    }

    /// Says plainly that nothing has happened yet — the reminder is an offer,
    /// not a report of work already done.
    public var body: String {
        localised("Open TidyFolder to see what would move. Nothing has been moved.")
    }
}

/// The system boundary, so the scheduling rules can be tested without asking a
/// real notification centre for permission.
public protocol ReminderBackend: Sendable {
    func currentAuthorization() async -> ReminderAuthorization
    func requestAuthorization() async -> ReminderAuthorization
    func replaceScheduled(_ reminders: [Reminder]) async
    func cancelAll() async
}

/// Keeps the system's scheduled reminders in step with the user's settings.
public actor ReminderScheduler {
    private let backend: any ReminderBackend
    private var authorization: ReminderAuthorization = .notDetermined

    public init(backend: any ReminderBackend) {
        self.backend = backend
    }

    public func currentAuthorization() -> ReminderAuthorization {
        authorization
    }

    public func refreshAuthorization() async {
        authorization = await backend.currentAuthorization()
    }

    /// Asks for permission only when a reminder is actually being set up, which
    /// is the moment the request makes sense to the person seeing it.
    @discardableResult
    public func requestAuthorizationIfNeeded() async -> ReminderAuthorization {
        await refreshAuthorization()
        guard authorization == .notDetermined else { return authorization }

        authorization = await backend.requestAuthorization()
        return authorization
    }

    /// Registers exactly the reminders that are switched on, replacing whatever
    /// was registered before.
    public func apply(_ reminders: [Reminder]) async {
        let wanted = reminders.filter(\.schedule.isEnabled)

        guard !wanted.isEmpty else {
            await backend.cancelAll()
            return
        }

        if authorization == .notDetermined {
            await requestAuthorizationIfNeeded()
        }

        guard authorization.canRemind else {
            // Without permission there is nothing to register; the settings
            // window reports why rather than leaving a switch that does nothing.
            await backend.cancelAll()
            return
        }

        await backend.replaceScheduled(wanted)
    }

    public func cancelAll() async {
        await backend.cancelAll()
    }
}
