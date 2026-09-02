internal import Foundation
internal import TidyDomain
@preconcurrency internal import UserNotifications

/// The real notification centre.
///
/// A calendar trigger rather than a timer the app owns: the system delivers it
/// whether or not TidyFolder is running, and delivering a reminder is the only
/// thing that needs to happen while the app is asleep — the tidy itself always
/// waits for the person.
public struct UserNotificationBackend: ReminderBackend {
    /// Lets the notification carry the folder, so tapping it opens the right one.
    public static let folderIdentifierKey = "folderID"

    public init() {}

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
        let granted = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])
        return granted == true ? .allowed : .denied
    }

    public func replaceScheduled(_ reminders: [Reminder]) async {
        let center = UNUserNotificationCenter.current()
        await cancelAll()

        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.userInfo = [
                Self.folderIdentifierKey: reminder.folderID.rawValue.uuidString
            ]

            let trigger = UNCalendarNotificationTrigger(
                dateMatching: reminder.schedule.matchingComponents,
                repeats: true
            )
            let request = UNNotificationRequest(
                identifier: reminder.requestIdentifier,
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
    }

    public func cancelAll() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix("tidyfolder.reminder.") }
        center.removePendingNotificationRequests(withIdentifiers: pending)
    }
}
