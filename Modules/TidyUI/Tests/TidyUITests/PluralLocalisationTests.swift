import Foundation
import Testing
import TidyDomain
@testable import TidyUI

@Suite("Counted things read correctly in both languages")
struct PluralLocalisationTests {
    private func format(_ key: String, _ language: String, _ counts: Int...) throws -> String {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(
            format: template,
            locale: Locale(identifier: language),
            arguments: counts.map { $0 as any CVarArg }
        )
    }

    @Test("English singular and plural")
    func english() throws {
        #expect(try format("%lld files", "en", 1) == "1 file")
        #expect(try format("%lld files", "en", 5) == "5 files")
    }

    /// Polish has three forms where English has two: 1 plik, 2 pliki, 5 plików.
    /// A `count == 1 ? … : …` ternary gets two of these wrong, which is why the
    /// counts go through a stringsdict rather than through Swift.
    @Test("Polish inflects across all three forms")
    func polish() throws {
        #expect(try format("%lld files", "pl", 1) == "1 plik")
        #expect(try format("%lld files", "pl", 2) == "2 pliki")
        #expect(try format("%lld files", "pl", 3) == "3 pliki")
        #expect(try format("%lld files", "pl", 5) == "5 plików")
        #expect(try format("%lld files", "pl", 12) == "12 plików")
        #expect(try format("%lld files", "pl", 22) == "22 pliki")
    }

    @Test("Folders inflect too")
    func otherNouns() throws {
        #expect(try format("%lld folders", "pl", 1) == "1 folder")
        #expect(try format("%lld folders", "pl", 4) == "4 foldery")
        #expect(try format("%lld folders", "pl", 9) == "9 folderów")
    }

    @Test("Days and hours inflect", arguments: [
        ("%lld days", "en", 1, "1 day"), ("%lld days", "en", 3, "3 days"),
        ("%lld days", "pl", 1, "1 dzień"), ("%lld days", "pl", 3, "3 dni"),
        ("%lld hours", "en", 1, "1 hour"), ("%lld hours", "pl", 1, "1 godzina"),
        ("%lld hours", "pl", 3, "3 godziny"), ("%lld hours", "pl", 12, "12 godzin"),
    ])
    func daysAndHours(key: String, language: String, count: Int, expected: String) throws {
        #expect(try format(key, language, count) == expected)
    }

    /// The date clause's word goes first and its count second; the singular
    /// drops the number where "in the last 1 day" would be stilted.
    @Test("A date clause binds its word and its count", arguments: [
        ("en", 1, "created in the last day"), ("en", 7, "created in the last 7 days"),
        ("pl", 1, "utworzone w ciągu ostatniego dnia"), ("pl", 7, "utworzone w ciągu ostatnich 7 dni"),
    ])
    func dateClause(language: String, count: Int, expected: String) throws {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))
        )
        let word = bundle.localizedString(forKey: "created", value: nil, table: nil)
        let template = bundle.localizedString(
            forKey: "%@ in the last %lld days", value: nil, table: nil
        )
        let clause = String(
            format: template,
            locale: Locale(identifier: language),
            arguments: [word as NSString, count as any CVarArg]
        )
        #expect(clause == expected)
    }

    /// A plural placed after a positional argument must carry its own position.
    /// Without one it silently restarts at argument 1 and reports the file count
    /// as the folder count — which reads perfectly and is wrong.
    @Test("A sentence with two counts binds each to the right number", arguments: ["en", "pl"])
    func twoCountsBindCorrectly(language: String) throws {
        let sentence = try format(
            "%lld of %lld files will move into %lld folders",
            language,
            2, 3, 1
        )

        #expect(sentence.contains("2"))
        #expect(sentence.contains("3"))
        if language == "en" {
            #expect(sentence == "2 of 3 files will move into 1 folder")
        } else {
            #expect(sentence.hasSuffix("1 folderu"))
        }
    }

    /// Counted in a .strings file, these read "Skipped: 1 files" in English
    /// too: a .strings value has no forms to choose between.
    @Test("English takes the singular at one, wherever a count stands", arguments: [
        ("Skipped: %lld files", [1], "Skipped: 1 file"),
        ("Skipped: %lld files", [3], "Skipped: 3 files"),
        ("Unsorted — %lld files won't move", [1], "Unsorted — 1 file won't move"),
        ("Unsorted — %lld files won't move", [4], "Unsorted — 4 files won't move"),
        ("%lld of %lld files will move into %lld folders", [1, 1, 1], "1 of 1 file will move into 1 folder"),
        ("%lld files ready in %@", [1], "1 file ready in %@"),
    ])
    func englishSingular(key: String, counts: [Int], expected: String) throws {
        let bundle = try #require(
            Bundle.module.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        var arguments: [any CVarArg] = counts.map { $0 as any CVarArg }
        if key.contains("%@") { arguments.append("%@" as NSString) }
        #expect(String(format: template, locale: Locale(identifier: "en"), arguments: arguments) == expected)
    }

    @Test("The across-folders summary binds both counts", arguments: ["en", "pl"])
    func acrossFoldersBinds(language: String) throws {
        let sentence = try format("%lld files ready across %lld folders", language, 7, 2)

        #expect(sentence.contains("7"))
        #expect(sentence.contains("2"))
    }

    @Test("Every plural key exists in both languages with all Polish forms")
    func everyPluralIsComplete() throws {
        let english = try Self.stringsdict("en")
        let polish = try Self.stringsdict("pl")

        #expect(Set(english.keys) == Set(polish.keys))
        #expect(!english.isEmpty)

        for (key, entry) in polish {
            for (name, value) in entry where name != "NSStringLocalizedFormatKey" {
                let forms = try #require(value as? [String: Any], "\(key).\(name)")
                for category in ["one", "few", "many", "other"] {
                    #expect(forms[category] != nil, "\(key).\(name) has no \(category)")
                }
            }
        }
    }

    /// A plain string cannot inflect: "%lld files" there reads "1 files", and
    /// in Polish is wrong for 1 and for 2 to 4, whichever form was written.
    /// A count followed by a counted noun belongs in the stringsdict, where
    /// each number takes its own form — and this is what finds one that was
    /// put in the wrong file.
    @Test("No plain string puts a counted noun after a count", arguments: ["en", "pl"])
    func noCountedNounInPlainStrings(language: String) throws {
        let strings = try TidyUICatalogueTests.strings(language)
        let offenders = strings
            .filter { _, value in Self.countsANoun(value) }
            .map(\.key)
            .sorted()

        #expect(offenders.isEmpty, "\(language): counted nouns in Localizable.strings: \(offenders)")
    }

    @Test("The check finds a counted noun, and only one", arguments: [
        ("Skipped: %lld files", true), ("Pominięto: %lld plików", true), ("%1$lld folders", true),
        ("Show All %lld", false), ("larger than %lld MB", false), ("%lld of %lld", false),
        ("%lld couldn’t move", false), ("Files you moved back (%lld)", false)
    ])
    func countedNounCheck(value: String, counts: Bool) {
        #expect(Self.countsANoun(value) == counts)
    }

    /// The nouns a count is put before in this module, in each form.
    private static let countedNouns: Set<String> = [
        "file", "files", "folder", "folders", "item", "items", "day", "days", "hour", "hours",
        "tidy", "tidies", "rule", "rules",
        "plik", "pliki", "plików", "pliku", "foldery", "folderów", "folderu",
        "element", "elementy", "elementów", "elementu", "dzień", "dni", "godzina", "godziny", "godzin",
        "reguła", "reguły", "reguł", "porządkowanie", "porządkowania", "porządkowań"
    ]

    static func countsANoun(_ value: String) -> Bool {
        value.matches(of: /%(?:\d+\$)?lld\s+(\p{L}+)/).contains {
            countedNouns.contains(String($0.output.1).lowercased())
        }
    }

    @Test(
        "A receipt's skipped files and the plan's unsorted ones are counted in both languages",
        arguments: [
            ("Skipped: %lld files", "en", 1, "Skipped: 1 file"),
            ("Skipped: %lld files", "en", 4, "Skipped: 4 files"),
            ("Skipped: %lld files", "pl", 1, "Pominięto: 1 plik"),
            ("Skipped: %lld files", "pl", 3, "Pominięto: 3 pliki"),
            ("Skipped: %lld files", "pl", 12, "Pominięto: 12 plików"),
            ("Skipped: %lld files", "pl", 22, "Pominięto: 22 pliki"),
            ("Unsorted — %lld files won't move", "en", 1, "Unsorted — 1 file won't move"),
            ("Unsorted — %lld files won't move", "en", 2, "Unsorted — 2 files won't move"),
            ("Unsorted — %lld files won't move", "pl", 1, "Nieposortowane — 1 plik nie zostanie przeniesiony"),
            ("Unsorted — %lld files won't move", "pl", 4, "Nieposortowane — 4 pliki nie zostaną przeniesione"),
            ("Unsorted — %lld files won't move", "pl", 5, "Nieposortowane — 5 plików nie zostanie przeniesionych")
        ]
    )
    func receiptAndUnsortedCounts(key: String, language: String, count: Int, expected: String) throws {
        #expect(try format(key, language, count) == expected)
    }

    static func stringsdict(_ language: String) throws -> [String: [String: Any]] {
        let url = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))?
                .url(forResource: "Localizable", withExtension: "stringsdict")
        )
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: [String: Any]])
    }
}

@MainActor
@Suite("Times are written the way the reader's Mac writes them")
struct ScheduleWordingTests {
    private var polish: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "pl_PL")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private var american: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test("A daily schedule reads as a sentence, with the time in it")
    func dailyReads() {
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 9, minute: 5)
        let sentence = FolderProfileViewModel.describe(schedule, calendar: american)

        #expect(sentence.contains("Every day at"))
        #expect(sentence.contains("9"))
        #expect(!sentence.contains("%"))
    }

    @Test("A weekly schedule names the day in the calendar's own language")
    func weeklyNamesTheDay() {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 6), hour: 17, minute: 0)

        #expect(FolderProfileViewModel.describe(schedule, calendar: american).contains("Friday"))
        #expect(FolderProfileViewModel.describe(schedule, calendar: polish).contains("piątek"))
    }

    /// "17:00" is right only where a 24-hour clock is. The same schedule has to
    /// read "5 PM" on a Mac set to a 12-hour one, which a hand-built
    /// "%02d:%02d" can never do.
    @Test("The clock follows the reader, not the code")
    func clockFollowsTheReader() {
        let hour = FolderProfileViewModel.self

        #expect(hour.describe(
            TidySchedule(isEnabled: true, cadence: .daily, hour: 17, minute: 0),
            calendar: american
        ).contains("5"))

        #expect(hour.describe(
            TidySchedule(isEnabled: true, cadence: .daily, hour: 17, minute: 0),
            calendar: polish
        ).contains("17"))
    }

    @Test("An out-of-range weekday falls back to the daily wording, not to nonsense")
    func outOfRangeWeekday() {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 99), hour: 7, minute: 0)
        let sentence = FolderProfileViewModel.describe(schedule, calendar: american)

        #expect(!sentence.isEmpty)
        #expect(!sentence.contains("99"))
    }
}

@MainActor
@Suite("The reminder picker and the sweep example follow the reader")
struct SettingsWordingTests {
    private var polish: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "pl_PL")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private var american: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return american.date(from: components)!
    }

    // MARK: The weekday the picker offers

    @Test("A weekday is named in the calendar's own language")
    func weekdayFollowsTheCalendar() {
        #expect(FolderProfileViewModel.weekdayName(6, calendar: american).contains("Friday"))
        #expect(FolderProfileViewModel.weekdayName(6, calendar: polish).contains("piątek"))
    }

    @Test("The first weekday is the calendar's first, not an off-by-one")
    func firstWeekdayIsSunday() {
        #expect(FolderProfileViewModel.weekdayName(1, calendar: american).contains("Sunday"))
        #expect(FolderProfileViewModel.weekdayName(7, calendar: american).contains("Saturday"))
    }

    @Test("A weekday outside the week falls back to words, not to nonsense")
    func outOfRangeWeekday() {
        let name = FolderProfileViewModel.weekdayName(99, calendar: american)

        #expect(!name.isEmpty)
        #expect(!name.contains("99"))
        #expect(!name.contains("%"))
    }

    // MARK: The archive sweep's example folder

    /// The example used to be written into the catalog as "2026-09", which read
    /// as this month and became a lie the month after.
    @Test("The example names the month it is read in")
    func exampleFollowsTheDate() {
        #expect(
            FolderProfileViewModel.archiveSweepExample(
                now: date(year: 2026, month: 9, day: 15),
                calendar: american
            ) == "Desktop Archive/2026-09"
        )
        #expect(
            FolderProfileViewModel.archiveSweepExample(
                now: date(year: 2027, month: 1, day: 3),
                calendar: american
            ) == "Desktop Archive/2027-01"
        )
    }

    @Test("The sentence carries the example rather than a placeholder")
    func descriptionCarriesTheExample() {
        let sentence = FolderProfileViewModel.archiveSweepDescription(
            now: date(year: 2027, month: 1, day: 3),
            calendar: american
        )

        #expect(sentence.contains("Desktop Archive/2027-01"))
        #expect(!sentence.contains("2026-09"))
        #expect(!sentence.contains("%@"))
    }
}
