import Foundation
import Testing
@testable import TidyDomain

@Suite("TidySchedule")
struct TidyScheduleTests {
    /// A fixed calendar, zone and locale. The zone matters because a schedule
    /// that only works in one timezone would be a bug worth catching; the locale
    /// matters because the description is deliberately localised, so the test
    /// has to name the language it is asserting in.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso)!
    }

    @Test("A schedule that is off never comes round")
    func disabledNeverFires() {
        #expect(TidySchedule.disabled.nextFireDate(after: date("2026-09-02T12:00:00+02:00"), calendar: calendar) == nil)
    }

    @Test("A daily schedule fires later the same day when the time is still ahead")
    func dailyLaterToday() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 17, minute: 0)

        let next = try #require(
            schedule.nextFireDate(after: date("2026-09-02T12:00:00+02:00"), calendar: calendar)
        )

        #expect(calendar.component(.hour, from: next) == 17)
        #expect(calendar.isDate(next, inSameDayAs: date("2026-09-02T12:00:00+02:00")))
    }

    @Test("A daily schedule rolls to tomorrow once the time has passed")
    func dailyRollsOver() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 9, minute: 30)

        let next = try #require(
            schedule.nextFireDate(after: date("2026-09-02T12:00:00+02:00"), calendar: calendar)
        )

        #expect(calendar.component(.day, from: next) == 3)
        #expect(calendar.component(.hour, from: next) == 9)
        #expect(calendar.component(.minute, from: next) == 30)
    }

    @Test("A weekly schedule lands on the chosen weekday")
    func weeklyLandsOnWeekday() throws {
        // 6 is Friday in Calendar's numbering.
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 6), hour: 17, minute: 0)

        // Wednesday.
        let next = try #require(
            schedule.nextFireDate(after: date("2026-09-02T12:00:00+02:00"), calendar: calendar)
        )

        #expect(calendar.component(.weekday, from: next) == 6)
        #expect(calendar.component(.hour, from: next) == 17)
    }

    @Test("A weekly schedule skips a week when today's slot has passed")
    func weeklySkipsToNextWeek() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 4), hour: 9, minute: 0)

        // Wednesday afternoon, after the 09:00 slot.
        let from = date("2026-09-02T12:00:00+02:00")
        let next = try #require(schedule.nextFireDate(after: from, calendar: calendar))

        #expect(calendar.component(.weekday, from: next) == 4)
        #expect(next.timeIntervalSince(from) > 6 * 24 * 3_600)
    }

    @Test("Matching components carry the weekday only for a weekly schedule")
    func matchingComponents() {
        let daily = TidySchedule(isEnabled: true, cadence: .daily, hour: 8, minute: 15)
        #expect(daily.matchingComponents.weekday == nil)
        #expect(daily.matchingComponents.hour == 8)
        #expect(daily.matchingComponents.minute == 15)

        let weekly = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 2), hour: 8, minute: 15)
        #expect(weekly.matchingComponents.weekday == 2)
    }

    @Test("The description reads the way a person would say it")
    func description() {
        let daily = TidySchedule(isEnabled: true, cadence: .daily, hour: 9, minute: 5)
        #expect(daily.describe(calendar: calendar) == "Every day at 09:05")

        let weekly = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 6), hour: 17, minute: 0)
        #expect(weekly.describe(calendar: calendar) == "Every Friday at 17:00")
    }

    @Test("An out-of-range weekday still describes something sensible")
    func outOfRangeWeekday() {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 99), hour: 7, minute: 0)

        #expect(schedule.describe(calendar: calendar) == "Every that day at 07:00")
    }

    @Test("Schedules round-trip through Codable")
    func codableRoundTrip() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 3), hour: 6, minute: 45)

        let data = try JSONEncoder().encode(schedule)

        #expect(try JSONDecoder().decode(TidySchedule.self, from: data) == schedule)
    }
}
