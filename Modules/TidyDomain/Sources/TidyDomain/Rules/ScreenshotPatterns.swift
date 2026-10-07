internal import Foundation

/// The filename patterns that mark a file as a screenshot or a screen
/// recording.
///
/// Held as a resource rather than in code so a language can be added without a
/// code change — and, more importantly, so *every* language's patterns are used
/// at once. Matching only the reader's language would be the obvious reading of
/// "localised", and the wrong one: a screenshot named in Polish is still a
/// screenshot on an English Mac, and someone who was sent one should not have to
/// know why the app ignored it.
public enum ScreenshotPatterns {
    /// Every pattern, from every language, lowercased for matching.
    public static let all: [String] = load()

    /// Kept for the case where the resource cannot be read at all. That is a
    /// broken build rather than a runtime condition — `resourceIsPresent` is
    /// asserted in the tests — but a Screenshots category that silently matches
    /// nothing would be worse than a short list.
    static let fallback = ["screenshot*", "screen shot*", "screen recording*", "zrzut ekranu*"]

    static var resourceIsPresent: Bool {
        Bundle.module.url(forResource: "ScreenshotPatterns", withExtension: "json") != nil
    }

    /// What the resource says about each language, or `nil` when it cannot be
    /// read.
    static let languages: [String: Language]? = {
        guard let url = Bundle.module.url(forResource: "ScreenshotPatterns", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(PatternFile.self, from: data)
        else { return nil }
        return file.languages
    }()

    static func patternsByLanguage() -> [String: [String]]? {
        languages?.mapValues(\.patterns)
    }

    /// The words macOS writes around a capture's date and time, from every
    /// language at once — "at" in "Screenshot 2026-09-02 at 10.15.44", "o" in
    /// Polish, "um" in German — so that a rename moving the date to the front
    /// can take them with it, whichever language named the file.
    ///
    /// Longest first, so a regular expression offered them in this order tries
    /// "a las" before any shorter word it begins with; ties alphabetically, so
    /// the order is the same on every run.
    static let connectors: [String] = {
        let words = languages.map { Set($0.values.flatMap(\.connectors)) } ?? fallbackConnectors
        return words.filter { !$0.isEmpty }.sorted {
            $0.count == $1.count ? $0 < $1 : $0.count > $1.count
        }
    }()

    /// The connectors of the fallback patterns' languages.
    static let fallbackConnectors: Set<String> = ["at", "o"]

    /// The morning and afternoon words a twelve-hour clock writes before the
    /// time — "오후" in "오후 2.23.12", "下午" in "下午2.23.12" — from every
    /// language at once, longest first.
    static let dayPeriodsBefore: [String] = gathered(
        languages.map { $0.values.flatMap(\.dayPeriods.before) } ?? []
    )

    /// The words a twelve-hour clock writes after the time — "PM", "a. m.",
    /// "μμ" — from every language at once, longest first.
    static let dayPeriodsAfter: [String] = gathered(
        languages.map { $0.values.flatMap(\.dayPeriods.after) } ?? fallbackDayPeriodsAfter
    )

    /// English's, which the fallback patterns' captures are named with.
    static let fallbackDayPeriodsAfter = ["AM", "PM"]

    /// Without blanks or repeats, longest first so a regular expression tries
    /// "a. m." before any shorter word it begins with, and ties alphabetically
    /// so the order is the same on every run. Repeats are judged without case,
    /// as the words are matched.
    private static func gathered(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }
    }

    private static func load() -> [String] {
        guard let byLanguage = patternsByLanguage() else { return fallback }

        // Sorted so the rule's condition is stable between runs: an unordered
        // dictionary would otherwise reshuffle it, and a rule that changes shape
        // for no reason is a rule nobody can diff.
        let patterns = byLanguage.values.flatMap { $0 }.map { $0.lowercased() }
        return patterns.isEmpty ? fallback : Set(patterns).sorted()
    }

    /// One language's entry in the resource.
    struct Language: Decodable {
        /// Screenshots and screen recordings in one list: they are filed
        /// together, and the extension tells them apart where anything needs to.
        let patterns: [String]
        /// The words this language's Mac writes around a capture's date and
        /// time. Kept beside the patterns so a language is added in one place.
        let connectors: [String]
        /// The morning and afternoon words of its twelve-hour clock, by the
        /// side of the time they are written on.
        let dayPeriods: DayPeriods

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            patterns = try container.decode([String].self, forKey: .patterns)
            connectors = try container.decodeIfPresent([String].self, forKey: .connectors) ?? []
            dayPeriods = try container.decodeIfPresent(DayPeriods.self, forKey: .dayPeriods) ?? DayPeriods()
        }

        private enum CodingKeys: String, CodingKey {
            case patterns, connectors, dayPeriods
        }
    }

    /// One language's morning and afternoon words: most write them after the
    /// time, and Chinese, Japanese, Korean, Hindi, Hungarian and Turkish
    /// before it. A language whose clock runs to 24 hours has none.
    struct DayPeriods: Decodable {
        var before: [String] = []
        var after: [String] = []

        init() {}

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            before = try container.decodeIfPresent([String].self, forKey: .before) ?? []
            after = try container.decodeIfPresent([String].self, forKey: .after) ?? []
        }

        private enum CodingKeys: String, CodingKey {
            case before, after
        }
    }

    private struct PatternFile: Decodable {
        let languages: [String: Language]
    }
}
