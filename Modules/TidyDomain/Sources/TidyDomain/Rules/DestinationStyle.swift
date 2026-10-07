public import Foundation

public enum DateGranularity: String, Hashable, Sendable, Codable, CaseIterable {
    case day
    case month
    case year
}

/// Where a rule's files go.
///
/// Most rules use one folder, but a sweep wants a dated one — the difference
/// between a category and an archive.
public enum DestinationStyle: Hashable, Sendable, Codable {
    case fixed
    /// "Desktop Archive/2026-09": grouped by date under the rule's folder.
    /// Month is the useful default — fine enough to find things again, coarse
    /// enough not to leave a folder full of folders.
    case dated(field: DateField, granularity: DateGranularity)

    /// The subfolder to add beneath the rule's own destination, if any.
    public func subfolder(for candidate: FileCandidate, calendar: Calendar = .current) -> String? {
        guard case let .dated(field, granularity) = self else { return nil }
        guard let date = candidate.date(for: field) else { return nil }

        // Gregorian whatever the user's region counts in, so a folder made in
        // Bangkok is "2026-08" and not "2569-08": see `gregorianInSameTimeZone`.
        let parts = calendar.gregorianInSameTimeZone.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year else { return nil }

        switch granularity {
        case .year:
            return String(format: "%04d", year)
        case .month:
            guard let month = parts.month else { return nil }
            return String(format: "%04d-%02d", year, month)
        case .day:
            guard let month = parts.month, let day = parts.day else { return nil }
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
    }
}
