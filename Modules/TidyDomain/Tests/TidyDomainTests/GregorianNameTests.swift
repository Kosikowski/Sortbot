import Foundation
import Testing
@testable import TidyDomain

/// Every date the app writes on disk — a rename's stamp, a dated folder, the
/// wrapper a dated destination files into — is counted on the Gregorian
/// calendar, whatever calendar the user's region uses. Only the time zone is
/// taken from the calendar handed in, because which day a file was made on
/// does depend on where its owner is.
@Suite("Dates written into names stay Gregorian")
struct GregorianNameTests {
    /// Midday in UTC, so every zone the calendars below are given is on the
    /// same day: 2570-01-15 Buddhist, Reiwa 9 Japanese, 1448-08-07 Umm al-Qura.
    private let midJanuary = Fixture.instant("2027-01-15T12:00:00Z")

    /// Half an hour before midnight UTC on New Year's Eve: still 2026 in
    /// Pago Pago, already 2027 in Bangkok.
    private let newYearsEve = Fixture.instant("2026-12-31T23:30:00Z")

    private func calendar(_ identifier: Calendar.Identifier, in zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = TimeZone(identifier: zone)!
        // The user's own locale, as `.current` would carry it: the digits it
        // would print are not what the stamp is written in.
        calendar.locale = Locale(identifier: "th_TH")
        return calendar
    }

    private func file(_ name: String, at date: Date) -> FileCandidate {
        FileCandidate(relativePath: name, createdAt: date, modifiedAt: date)
    }

    static let regionalCalendars: [Calendar.Identifier] = [.buddhist, .japanese, .islamicUmmAlQura]

    @Test("A date prefix is written on the Gregorian calendar", arguments: regionalCalendars)
    func datePrefix(identifier: Calendar.Identifier) {
        let name = RenameStyle.datePrefix(field: .created)
            .newName(for: file("Report.pdf", at: midJanuary), calendar: calendar(identifier))

        #expect(name == "2027-01-15 Report.pdf")
    }

    @Test("A sortable date is written on the Gregorian calendar", arguments: regionalCalendars)
    func sortableDate(identifier: Calendar.Identifier) {
        let name = RenameStyle.sortableDate(field: .created).newName(
            for: file("Screenshot 2027-01-15 at 10.15.44.png", at: midJanuary),
            calendar: calendar(identifier)
        )

        #expect(name == "2027-01-15 Screenshot.png")
    }

    @Test(
        "A dated folder is named on the Gregorian calendar",
        arguments: regionalCalendars,
        [(DateGranularity.year, "2027"), (.month, "2027-01"), (.day, "2027-01-15")]
    )
    func datedFolder(identifier: Calendar.Identifier, expectation: (DateGranularity, String)) {
        let (granularity, expected) = expectation
        let style = DestinationStyle.dated(field: .modified, granularity: granularity)

        #expect(style.subfolder(for: file("a.png", at: midJanuary), calendar: calendar(identifier)) == expected)
    }

    @Test("A dated destination's wrapper is named on the Gregorian calendar", arguments: regionalCalendars)
    func wrapper(identifier: Calendar.Identifier) {
        let setting = DestinationSetting.folder(id: FolderID(), isDated: true)

        #expect(setting.wrapperDirectory(on: midJanuary, calendar: calendar(identifier)) == "Sorted 2027-01-15")
        #expect(
            DestinationSetting.datedWrapperDirectory(on: midJanuary, calendar: calendar(identifier))
                == "Sorted 2027-01-15"
        )
    }

    /// The calendar is replaced, its zone is not: the same instant is New
    /// Year's Eve on one side of the date line and New Year's Day on the other.
    @Test(
        "The day is still the one in the given calendar's time zone",
        arguments: [
            (Calendar.Identifier.buddhist, "Pacific/Pago_Pago", "2026-12-31"),
            (.buddhist, "Asia/Bangkok", "2027-01-01"),
            (.japanese, "Pacific/Pago_Pago", "2026-12-31"),
            (.japanese, "Asia/Tokyo", "2027-01-01"),
            (.islamicUmmAlQura, "America/Los_Angeles", "2026-12-31"),
            (.islamicUmmAlQura, "Asia/Riyadh", "2027-01-01"),
            (.gregorian, "Pacific/Pago_Pago", "2026-12-31"),
            (.gregorian, "Pacific/Kiritimati", "2027-01-01")
        ]
    )
    func zoneIsKept(identifier: Calendar.Identifier, zone: String, day: String) {
        let calendar = calendar(identifier, in: zone)
        let candidate = file("Report.pdf", at: newYearsEve)

        #expect(RenameStyle.datePrefix(field: .created).newName(for: candidate, calendar: calendar) == "\(day) Report.pdf")
        #expect(
            DestinationStyle.dated(field: .modified, granularity: .day)
                .subfolder(for: candidate, calendar: calendar) == day
        )
        #expect(DestinationSetting.datedWrapperDirectory(on: newYearsEve, calendar: calendar) == "Sorted \(day)")
    }

    @Test("A Gregorian calendar is used as it is, zone and all")
    func gregorianIsUnchanged() {
        let warsaw = Fixture.warsaw

        #expect(warsaw.gregorianInSameTimeZone == warsaw)
    }

    @Test("Any other calendar becomes Gregorian in the same zone", arguments: regionalCalendars)
    func otherCalendarsAreReplaced(identifier: Calendar.Identifier) {
        let regional = calendar(identifier, in: "Asia/Tokyo")

        let gregorian = regional.gregorianInSameTimeZone

        #expect(gregorian.identifier == .gregorian)
        #expect(gregorian.timeZone == TimeZone(identifier: "Asia/Tokyo"))
    }
}
