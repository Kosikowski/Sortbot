public import Foundation

/// When to remind the user that a folder could be tidied.
///
/// A reminder, never an action: the schedule decides *when to ask*, and the
/// person still decides whether to go ahead. That is the whole difference
/// between this and an organiser that rearranges things behind your back.
public struct TidySchedule: Hashable, Sendable, Codable {
    public enum Cadence: Hashable, Sendable, Codable {
        case daily
        /// `weekday` follows `Calendar`: 1 is Sunday.
        case weekly(weekday: Int)
    }

    public var isEnabled: Bool
    public var cadence: Cadence
    public var hour: Int
    public var minute: Int

    public static let disabled = TidySchedule()

    public init(
        isEnabled: Bool = false,
        cadence: Cadence = .weekly(weekday: 6),
        hour: Int = 17,
        minute: Int = 0
    ) {
        self.isEnabled = isEnabled
        self.cadence = cadence
        self.hour = hour
        self.minute = minute
    }

    /// The components a calendar trigger matches on.
    public var matchingComponents: DateComponents {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        if case let .weekly(weekday) = cadence {
            components.weekday = weekday
        }
        return components
    }

    /// The next time this schedule comes round, or `nil` when it is off.
    ///
    /// Delegated to `Calendar` rather than arithmetic on seconds, so daylight
    /// saving and month ends are handled by the thing that knows about them.
    public func nextFireDate(after date: Date, calendar: Calendar = .current) -> Date? {
        guard isEnabled else { return nil }
        return calendar.nextDate(
            after: date,
            matching: matchingComponents,
            matchingPolicy: .nextTime
        )
    }

    /// The time of day this schedule fires, as a date to be formatted.
    ///
    /// A date rather than a string: "17:00" is only right for readers who use a
    /// 24-hour clock, and the domain has no business deciding that. Formatting
    /// belongs where the reader's locale is known.
    public func timeOfDay(on reference: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: reference
        ) ?? reference
    }

    /// The weekday this schedule fires on, or `nil` when it fires every day.
    public var weekday: Int? {
        if case let .weekly(weekday) = cadence { return weekday }
        return nil
    }
}
