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

    @Test("The time of day is given as a date, for the reader's locale to format")
    func timeOfDay() {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 9, minute: 5)
        let components = calendar.dateComponents(
            [.hour, .minute],
            from: schedule.timeOfDay(calendar: calendar)
        )

        #expect(components.hour == 9)
        #expect(components.minute == 5)
    }

    @Test("A daily schedule names no weekday; a weekly one does")
    func weekday() {
        #expect(TidySchedule(cadence: .daily).weekday == nil)
        #expect(TidySchedule(cadence: .weekly(weekday: 6)).weekday == 6)
    }

    @Test("A time outside the clock is clamped to one that exists")
    func clampsTimeOfDay() {
        let tooLate = TidySchedule(hour: 25, minute: 99)
        #expect(tooLate.hour == 23)
        #expect(tooLate.minute == 59)

        let tooEarly = TidySchedule(hour: -1, minute: -30)
        #expect(tooEarly.hour == 0)
        #expect(tooEarly.minute == 0)
    }

    @Test("A time assigned after the fact is clamped as well")
    func clampsOnAssignment() {
        var schedule = TidySchedule(isEnabled: true, cadence: .daily)
        schedule.hour = 99
        schedule.minute = 61

        #expect(schedule.hour == 23)
        #expect(schedule.minute == 59)
    }

    @Test("A schedule given an impossible time still comes round")
    func clampedScheduleStillFires() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 25, minute: 0)

        // Unclamped, no date would ever match these components, and the reminder
        // would go quiet without anything looking wrong.
        let next = try #require(
            schedule.nextFireDate(after: date("2026-09-02T12:00:00+02:00"), calendar: calendar)
        )

        #expect(calendar.component(.hour, from: next) == 23)
    }

    @Test("A weekday outside the week is clamped into it")
    func clampsWeekday() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 9), hour: 9, minute: 0)

        #expect(schedule.weekday == 7)
        #expect(schedule.matchingComponents.weekday == 7)

        let next = try #require(
            schedule.nextFireDate(after: date("2026-09-02T12:00:00+02:00"), calendar: calendar)
        )
        #expect(calendar.component(.weekday, from: next) == 7)
    }

    @Test("A stored time outside the clock is clamped on the way in")
    func decodingClampsTime() throws {
        // Built by encoding a current schedule and editing the fields, so the
        // fixture cannot drift from the real encoding.
        let encoded = try JSONEncoder().encode(
            TidySchedule(isEnabled: true, cadence: .weekly(weekday: 3), hour: 6, minute: 45)
        )
        var fields = try #require(
            try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        fields["hour"] = 30
        fields["minute"] = -5
        let stored = try JSONSerialization.data(withJSONObject: fields)

        let schedule = try JSONDecoder().decode(TidySchedule.self, from: stored)

        #expect(schedule.hour == 23)
        #expect(schedule.minute == 0)
        #expect(schedule.isEnabled)
        #expect(schedule.cadence == .weekly(weekday: 3))
    }

    @Test("A schedule saved before the times were clamped still decodes")
    func decodesSchedulesSavedEarlier() throws {
        let legacy = Data(
            #"{"isEnabled":true,"cadence":{"weekly":{"weekday":3}},"hour":6,"minute":45}"#.utf8
        )

        let schedule = try JSONDecoder().decode(TidySchedule.self, from: legacy)

        #expect(
            schedule == TidySchedule(isEnabled: true, cadence: .weekly(weekday: 3), hour: 6, minute: 45)
        )
    }

    @Test("Schedules round-trip through Codable")
    func codableRoundTrip() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 3), hour: 6, minute: 45)

        let data = try JSONEncoder().encode(schedule)

        #expect(try JSONDecoder().decode(TidySchedule.self, from: data) == schedule)
    }

    @Test("A daily schedule round-trips as daily")
    func dailyRoundTrip() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 0, minute: 0)

        let data = try JSONEncoder().encode(schedule)

        #expect(try JSONDecoder().decode(TidySchedule.self, from: data) == schedule)
    }

    @Test("Off until asked for, and Friday at five once switched on")
    func defaults() {
        let schedule = TidySchedule()

        #expect(schedule == .disabled)
        #expect(!schedule.isEnabled)
        #expect(schedule.cadence == .weekly(weekday: 6))
        #expect(schedule.hour == 17)
        #expect(schedule.minute == 0)
    }

    /// "After" is strict. Asked at the very minute it fires — as a reminder
    /// that has just been delivered asks for its successor — the answer must be
    /// the next occasion, or it would fire twice.
    @Test("Asked at the moment it fires, a schedule points at its next occasion")
    func fireTimeItselfIsNotNext() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 17, minute: 0)
        let firing = date("2026-09-02T17:00:00+02:00")

        let next = try #require(schedule.nextFireDate(after: firing, calendar: calendar))

        #expect(next == date("2026-09-03T17:00:00+02:00"))
    }

    @Test("A weekly schedule on today's weekday fires today while its time is ahead")
    func weeklyLaterToday() throws {
        // Wednesday morning, with a Wednesday 17:00 slot still to come.
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 4), hour: 17, minute: 0)

        let next = try #require(schedule.nextFireDate(after: date("2026-09-02T08:00:00+02:00"), calendar: calendar))

        #expect(next == date("2026-09-02T17:00:00+02:00"))
    }

    @Test("A weekly schedule carries over the end of the year")
    func weeklyAcrossNewYear() throws {
        // Wednesday 30 December; the next Monday is in the new year.
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 2), hour: 9, minute: 0)

        let next = try #require(schedule.nextFireDate(after: date("2026-12-30T12:00:00+01:00"), calendar: calendar))

        #expect(next == date("2027-01-04T09:00:00+01:00"))
    }

    @Test("A daily schedule carries over the end of a short month")
    func dailyAcrossMonthEnd() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 8, minute: 0)

        let next = try #require(schedule.nextFireDate(after: date("2027-02-28T20:00:00+01:00"), calendar: calendar))

        #expect(next == date("2027-03-01T08:00:00+01:00"))
    }

    /// On 29 March 2026 Warsaw's clocks jump from 02:00 to 03:00, so 02:30
    /// never happens. The reminder comes as soon as the clocks resume rather
    /// than being skipped for the day.
    @Test("A time the clocks skip fires as soon as they resume")
    func springForwardGap() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 2, minute: 30)

        let next = try #require(schedule.nextFireDate(after: date("2026-03-29T00:00:00+01:00"), calendar: calendar))

        #expect(next == date("2026-03-29T03:00:00+02:00"))
    }

    /// On 25 October 2026 Warsaw's clocks go back from 03:00 to 02:00, so
    /// 02:30 happens twice.
    @Test("A time the clocks repeat fires once, the first time")
    func fallBackRepeat() throws {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 2, minute: 30)

        let first = try #require(schedule.nextFireDate(after: date("2026-10-25T00:00:00+02:00"), calendar: calendar))
        let second = try #require(schedule.nextFireDate(after: first, calendar: calendar))

        #expect(first == date("2026-10-25T02:30:00+02:00"))
        #expect(second == date("2026-10-26T02:30:00+01:00"))
    }

    @Test("A weekday below the week is clamped to its first day")
    func clampsWeekdayBelowRange() {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 0))

        #expect(schedule.weekday == 1)
        #expect(schedule.matchingComponents.weekday == 1)
    }

    @Test("The time of day is taken on the day it is asked about")
    func timeOfDayOnAGivenDay() {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 9, minute: 5)

        let time = schedule.timeOfDay(on: date("2026-12-31T20:00:00+01:00"), calendar: calendar)

        #expect(time == date("2026-12-31T09:05:00+01:00"))
    }
}
