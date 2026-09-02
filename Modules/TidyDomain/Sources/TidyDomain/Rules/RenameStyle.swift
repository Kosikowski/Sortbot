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
    public func newName(for candidate: FileCandidate, calendar: Calendar = .current) -> String {
        switch self {
        case .keepOriginal:
            return candidate.name

        case let .datePrefix(field):
            guard let date = candidate.date(for: field) else { return candidate.name }
            return Self.join(prefix: Self.stamp(date, calendar: calendar), name: candidate.name)

        case let .sortableDate(field):
            guard let date = candidate.date(for: field) else { return candidate.name }
            let base = Self.strippingDates(from: candidate.baseName)
            let stamp = Self.stamp(date, calendar: calendar)
            let extensionPart = RelativePath.pathExtension(of: candidate.name)
            let cleaned = base.isEmpty ? candidate.baseName : base
            return extensionPart.isEmpty
                ? "\(stamp) \(cleaned)"
                : "\(stamp) \(cleaned).\(extensionPart)"
        }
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
        hasDatePrefix(name) ? name : "\(prefix) \(name)"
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
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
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

        // Any run that looks like a date or a time, in the orders these actually
        // appear in file names.
        let patterns = [
            "\\d{4}[-_.]\\d{2}[-_.]\\d{2}",
            "\\d{2}[-_.]\\d{2}[-_.]\\d{4}",
            "\\d{1,2}[.:]\\d{2}([.:]\\d{2})?\\s*(AM|PM|am|pm)?"
        ]
        for pattern in patterns {
            result = result.replacingOccurrences(
                of: pattern,
                with: " ",
                options: .regularExpression
            )
        }

        result = result.replacingOccurrences(
            of: "\\s+(at|on)\\s*$",
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        result = result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " -_.,"))
    }
}
