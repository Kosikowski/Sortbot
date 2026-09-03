internal import Foundation
internal import os
internal import TidyDomain
@preconcurrency internal import UserNotifications

/// Nothing about the folder or its files: a scheduling failure is the system's,
/// and its domain and code are what identify it.
private let log = Logger(
    subsystem: "com.mateuszkosikowski.TidyFolder.TidyNotifications",
    category: "UserNotificationBackend"
)

/// The real notification centre.
///
/// A calendar trigger rather than a timer the app owns: the system delivers it
/// whether or not TidyFolder is running, and delivering a reminder is the only
/// thing that needs to happen while the app is asleep — the tidy itself always
/// waits for the person.
public struct UserNotificationBackend: ReminderBackend {
    /// Lets the notification carry the folder, so tapping it opens the right one.
    public static let folderIdentifierKey = "folderID"

    /// The category every reminder is filed under, which is what gives it the
    /// Preview button.
    public static let categoryIdentifier = "tidyfolder.reminder"
    /// The button spec 03 §5.1 asks for by name.
    public static let previewActionIdentifier = "tidyfolder.reminder.preview"

    public init() {}

    /// Registers the reminder's one action with the system.
    ///
    /// Called once at launch rather than beside each request: categories are a
    /// property of the process, and a notification delivered before they are
    /// registered shows no buttons at all — including one that was scheduled by
    /// a previous run of the app, which is the ordinary case for a reminder.
    ///
    /// The action opens the app deliberately. A reminder is an offer to look at
    /// a plan, so there is nothing it could usefully do in the background, and
    /// `.foreground` is what says that to the system.
    public static func registerActions() {
        let preview = UNNotificationAction(
            identifier: previewActionIdentifier,
            title: localised("Preview"),
            options: [.foreground]
        )
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(
                identifier: categoryIdentifier,
                actions: [preview],
                intentIdentifiers: [],
                options: []
            )
        ])
    }

    public func currentAuthorization() async -> ReminderAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: .allowed
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .notDetermined
        }
    }

    public func requestAuthorization() async -> ReminderAuthorization {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
            return granted ? .allowed : .denied
        } catch {
            // Treated as a refusal because the app is equally unable to remind
            // anyone either way, but a thrown error is not something the user
            // did: the log is the only place that difference survives.
            let failure = error as NSError
            log.error(
                "Asking for permission to remind failed: \(failure.domain, privacy: .public) \(failure.code)"
            )
            return .denied
        }
    }

    public func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
        let center = UNUserNotificationCenter.current()
        await cancelAll()

        var scheduled: [Reminder] = []
        var unscheduled: [UnscheduledReminder] = []

        for reminder in reminders {
            do {
                try await center.add(Self.request(for: reminder))
                scheduled.append(reminder)
            } catch {
                // Reported rather than swallowed. A reminder the system refused
                // is silent in exactly the way one that was never asked for is,
                // and the settings window is the only place that can say so.
                let failure = error as NSError
                log.error(
                    "Filing a reminder failed: \(failure.domain, privacy: .public) \(failure.code)"
                )
                unscheduled.append(UnscheduledReminder(reminder: reminder, reason: .refused(error)))
            }
        }

        return ReminderSchedulingOutcome(scheduled: scheduled, unscheduled: unscheduled)
    }

    public func cancelAll() async {
        let center = UNUserNotificationCenter.current()

        let pending = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter(Reminder.isOurs)
        center.removePendingNotificationRequests(withIdentifiers: pending)

        // The delivered ones too. A reminder from last Friday sitting in
        // Notification Centre still asks the user to tidy a folder they may have
        // stopped watching since, and clearing only the pending ones leaves it
        // there for as long as they ignore it.
        let delivered = await center.deliveredNotifications()
            .map(\.request.identifier)
            .filter(Reminder.isOurs)
        center.removeDeliveredNotifications(withIdentifiers: delivered)
    }

    /// The request one reminder is filed as.
    ///
    /// Separated from the filing so what the user actually receives can be read
    /// in a test, without a notification centre to ask.
    static func request(for reminder: Reminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        // A reminder nobody hears is not a reminder, and the sound is half of
        // what the authorisation above asks the user for.
        content.sound = .default
        // What gives the reminder its Preview button. A request filed without
        // it is delivered as a plain banner, which is still tappable — so the
        // button is an affordance, never the only way through.
        content.categoryIdentifier = Self.categoryIdentifier
        content.userInfo = [
            Self.folderIdentifierKey: reminder.folderID.rawValue.uuidString
        ]

        return UNNotificationRequest(
            identifier: reminder.requestIdentifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(
                dateMatching: reminder.schedule.matchingComponents,
                repeats: true
            )
        )
    }
}
