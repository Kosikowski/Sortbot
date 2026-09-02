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
    /// Hour of the day, always within 0...23.
    public var hour: Int {
        didSet { hour = Self.clamped(hour, to: 0 ... 23) }
    }

    /// Minute of the hour, always within 0...59.
    public var minute: Int {
        didSet { minute = Self.clamped(minute, to: 0 ... 59) }
    }

    public static let disabled = TidySchedule()

    /// Times outside the clock are clamped to the nearest one that exists,
    /// rather than stored as given.
    ///
    /// A schedule that holds hour 25 is not "off" and is not an error anyone
    /// sees: it simply never comes round, because no date matches it. Clamping
    /// keeps the type's promise — an enabled schedule fires — and clamping
    /// rather than refusing keeps a settings file written by a future version,
    /// or by hand, from taking the reminder away entirely.
    public init(
        isEnabled: Bool = false,
        cadence: Cadence = .weekly(weekday: 6),
        hour: Int = 17,
        minute: Int = 0
    ) {
        self.isEnabled = isEnabled
        self.cadence = cadence
        self.hour = Self.clamped(hour, to: 0 ... 23)
        self.minute = Self.clamped(minute, to: 0 ... 59)
    }

    /// Decoded through the memberwise initialiser so a stored time outside the
    /// clock is clamped exactly as a supplied one is, rather than slipping past
    /// the invariant on its way in from disk.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try container.decode(Bool.self, forKey: .isEnabled),
            cadence: try container.decode(Cadence.self, forKey: .cadence),
            hour: try container.decode(Int.self, forKey: .hour),
            minute: try container.decode(Int.self, forKey: .minute)
        )
    }

    private static func clamped(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// The components a calendar trigger matches on.
    public var matchingComponents: DateComponents {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        if let weekday {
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
    ///
    /// Clamped into `Calendar`'s 1...7 for the same reason the time is: a
    /// weekday no week contains would leave an enabled schedule that never comes
    /// round. This is the only reader of the cadence's number, so clamping here
    /// covers every use of it.
    public var weekday: Int? {
        if case let .weekly(weekday) = cadence { return Self.clamped(weekday, to: 1 ... 7) }
        return nil
    }
}
