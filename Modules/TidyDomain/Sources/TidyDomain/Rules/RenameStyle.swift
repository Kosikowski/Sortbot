public import Foundation

/// How a rule renames the files it moves.
///
/// Renaming is opt-in per rule and never the default: a file's name is the
/// user's, and changing it is a bigger liberty than moving it.
public enum RenameStyle: Hashable, Sendable, Codable {
    case keepOriginal
    /// "2026-09-02 Report.pdf" — sorts chronologically in any file browser,
    /// which is the point of putting the date first.
    case datePrefix(field: DateField)
    /// Strips a leading date the source already put there, then re-adds it in a
    /// sortable form: "Screenshot 2026-09-02 at 10.15.png" reads better as
    /// "2026-09-02 Screenshot.png".
    case sortableDate(field: DateField)

    public var isRenaming: Bool {
        self != .keepOriginal
    }

    /// The name a file should take. Returns the original when nothing applies,
    /// so a missing date never produces a half-formed name.
    ///
    /// The day is the one it is in `calendar`'s time zone, written on the
    /// Gregorian calendar whatever calendar that is.
    public func newName(for candidate: FileCandidate, calendar: Calendar = .current) -> String {
        switch self {
        case .keepOriginal:
            return candidate.name

        case let .datePrefix(field):
            guard let date = candidate.date(for: field) else { return candidate.name }
            return Self.join(prefix: Self.stamp(date, calendar: calendar), name: candidate.name)

        case let .sortableDate(field):
            guard let date = candidate.date(for: field) else { return candidate.name }
            let (base, ext) = NameResolver.nameParts(of: candidate.name)
            let stripped = Self.strippingDates(from: base)
            let cleaned = stripped.isEmpty ? base : stripped
            return Self.stamped(cleaned, with: Self.stamp(date, calendar: calendar), extension: ext)
        }
    }

    /// "2026-09-02 Report.pdf", with "Report" cut short if the stamp would
    /// take the name past what the volume can hold.
    ///
    /// A name 245 bytes long has no room for eleven more, and nothing later
    /// shortens it: the preview would promise a name the move could not give.
    /// The stamp and the extension are kept whole — the one is the point of
    /// the style, the other what opens the file.
    private static func stamped(_ base: String, with stamp: String, extension ext: String) -> String {
        NameResolver.fitting(base, after: "\(stamp) ", before: ext.isEmpty ? "" : ".\(ext)")
    }

    /// Adds the stamp unless the name already opens with a date of this shape —
    /// any date, not only today's.
    ///
    /// A name that already leads with a date already sorts chronologically,
    /// which is the whole point of the style, so a second stamp would buy
    /// nothing and cost the reader ("2026-09-02 2020-01-01 Report.pdf").
    /// Replacing the date that is there is not this style's business either: it
    /// is part of the name the file arrived with, and overwriting it would
    /// change what the name says. `.sortableDate` is the style that promises to
    /// put the file's own date at the front, and it strips first.
    private static func join(prefix: String, name: String) -> String {
        guard !hasDatePrefix(name) else { return name }
        let (base, ext) = NameResolver.nameParts(of: name)
        return stamped(base, with: prefix, extension: ext)
    }

    /// Whether the name opens with a "2026-09-02" run — the shape `stamp`
    /// writes. Shape only: see `strippingDates` on why that is the trade.
    private static func hasDatePrefix(_ name: String) -> Bool {
        name.range(
            of: "^\\d{4}-\\d{2}-\\d{2}(?!\\d)",
            options: .regularExpression
        ) != nil
    }

    private static func stamp(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.gregorianInSameTimeZone.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return "" }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Removes date-like runs and the filler words that surround them, so a name
    /// is not left saying "Screenshot at ." once its date has moved to the front.
    ///
    /// Shape-based, and knowingly so: nothing here can tell a date from a serial
    /// number wearing the same digits, so "Part 12.34.56" loses its number the
    /// way "Screenshot 10.15.44" loses its time. The trade is worth making for a
    /// style whose entire purpose is to move a date to the front — a name whose
    /// digits must survive intact belongs under `.datePrefix`, which adds and
    /// never removes.
    private static func strippingDates(from name: String) -> String {
        var result = name

        // A date and the time after it first, as one stamp, with the words
        // macOS writes around them in whichever language made the file.
        // Taken a run at a time, the date and the time would leave the word
        // between them behind: "Zrzut ekranu 2026-09-02 o 10.15.44" was
        // "Zrzut ekranu o".
        result = result.replacingOccurrences(
            of: capturedStamp,
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )

        // Then any run left that looks like a date or a time, in the orders
        // these actually appear in file names.
        let patterns = [
            "\\d{4}[-_.]\\d{2}[-_.]\\d{2}",
            "\\d{2}[-_.]\\d{2}[-_.]\\d{4}",
            timeOfDay
        ]
        for pattern in patterns {
            result = result.replacingOccurrences(
                of: pattern,
                with: " ",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        // English names written by hand leave a word before a date on its
        // own: "Notes on 2026-09-02".
        result = result.replacingOccurrences(
            of: "\\s+(at|on)\\s*$",
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        result = result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " -_.,"))
    }

    /// A date, the time after it, and any of the words macOS writes around
    /// the two — `ScreenshotPatterns.connectors`, every language's at once,
    /// as the patterns that recognise a capture are.
    ///
    /// The words are taken only where they touch the stamp: between the date
    /// and the time ("um", "kl.", "a la(s)", and the "오후" or "下午" a
    /// twelve-hour clock writes first, however it is spaced), before the date
    /// ("le" in Canadian French, "din" in Romanian, the dash in Russian) or
    /// after the time ("पर" in Hindi, and "PM" or "a. m."). A word that
    /// belongs to a date being cut out means nothing once it is gone, and one
    /// that does not touch a date and a time is the name's own. At the outer
    /// edges only whole words count, so "le" is never the end of "Kale".
    /// Spaces, no-break spaces and commas may sit between any of them, as
    /// they do in Czech, Russian, Greek and European Portuguese.
    private static let capturedStamp: String = {
        let date = "(?:\\d{4}[-_.]\\d{2}[-_.]\\d{2}|\\d{2}[-_.]\\d{2}[-_.]\\d{4})"
        let time = timeOfDay
        let gap = "[\\s,]*"
        let connectors = ScreenshotPatterns.connectors
        guard let word = alternatives(connectors),
              let between = alternatives(connectors + ScreenshotPatterns.dayPeriodsBefore)
        else { return date + gap + time }

        return "(?:\(wordStarts)\(word)\(gap))?"
            + "\(date)\(gap)(?:\(between)\(gap))*\(time)"
            + "(?:\(gap)\(word)\(wordEnds))?"
    }()

    /// A time of day, with the morning or afternoon word a twelve-hour clock
    /// writes beside it — `ScreenshotPatterns.dayPeriodsBefore` and
    /// `dayPeriodsAfter`, every language's at once, each only on its own side
    /// of the time and only as a whole word. It was English's AM and PM alone,
    /// so "10.15.44 a. m." kept its "a. m." and "10.15.44 μμ" its "μμ".
    private static let timeOfDay: String = {
        let clock = "\\d{1,2}[.:]\\d{2}(?:[.:]\\d{2})?"
        let before = alternatives(ScreenshotPatterns.dayPeriodsBefore, anySpace: true)
        let after = alternatives(ScreenshotPatterns.dayPeriodsAfter, anySpace: true)
        return (before.map { "(?:\(wordStarts)\($0)\\s*)?" } ?? "")
            + clock
            + (after.map { "(?:\\s*\($0)\(wordEnds))?" } ?? "")
    }()

    /// Words offered to a regular expression as one choice, or `nil` for none.
    ///
    /// - Parameter anySpace: whether a space inside a word stands for any
    ///   space, or none: macOS writes "a. m." with a narrow no-break space in
    ///   the middle, and people type it with an ordinary one or without.
    private static func alternatives(_ words: [String], anySpace: Bool = false) -> String? {
        guard !words.isEmpty else { return nil }
        let escaped = words.map { word in
            let pattern = NSRegularExpression.escapedPattern(for: word)
            return anySpace ? pattern.replacingOccurrences(of: " ", with: "\\s*") : pattern
        }
        return "(?:\(escaped.joined(separator: "|")))"
    }

    /// Where a word may begin and end: not inside another, so "le" is never
    /// the end of "Kale".
    private static let wordStarts = "(?<![\\p{L}\\p{M}\\p{N}])"
    private static let wordEnds = "(?![\\p{L}\\p{M}\\p{N}])"
}

extension Calendar {
    /// The Gregorian calendar in this calendar's time zone: the one every date
    /// the app writes into a name on disk is counted in.
    ///
    /// The calendar handed in is the user's, and the user's may be Buddhist,
    /// Japanese or Islamic. Counted in those, a file made on 15 January 2027 is
    /// stamped "2570-01-15", "0009-01-15" or "1448-08-07" — names that no longer
    /// sort beside the ones cameras, other apps and other Macs write, and that
    /// mean something different to the next person who reads them. Pinning the
    /// digits was never enough; the count has to be pinned too.
    ///
    /// The zone is kept, because which side of midnight a file was made on
    /// does depend on where the user is: that part of the calendar is theirs.
    var gregorianInSameTimeZone: Calendar {
        guard identifier != .gregorian else { return self }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        return gregorian
    }
}
