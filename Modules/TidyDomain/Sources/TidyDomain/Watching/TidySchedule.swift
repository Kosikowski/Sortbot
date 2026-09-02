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

    /// How the schedule reads in the settings window.
    public func describe(calendar: Calendar = .current) -> String {
        let time = String(format: "%02d:%02d", hour, minute)
        switch cadence {
        case .daily:
            return "Every day at \(time)"
        case let .weekly(weekday):
            let names = calendar.weekdaySymbols
            let index = weekday - 1
            let name = names.indices.contains(index) ? names[index] : "that day"
            return "Every \(name) at \(time)"
        }
    }
}
