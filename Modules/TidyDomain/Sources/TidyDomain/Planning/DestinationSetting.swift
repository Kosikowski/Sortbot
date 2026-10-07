public import Foundation

/// Where a tidy files what it moves.
///
/// In place is the default and stays the default: category folders inside the
/// folder being tidied need no second permission grant, and they match what
/// "tidy this folder" means to the person who dropped it. Filing into another
/// folder is the deliberate alternative, and it costs a grant of its own.
public enum DestinationSetting: Hashable, Sendable, Codable {
    /// Category folders are created inside the folder being tidied.
    case inPlace
    /// Category folders are created inside another folder the user has granted.
    ///
    /// `isDated` wraps each tidy in a folder of its own — "Sorted 2026-09-03" —
    /// so a destination collecting many tidies stays readable instead of
    /// becoming one flat pile of categories.
    case folder(id: FolderID, isDated: Bool)

    /// The granted folder files are filed into, or nil when they stay put.
    public var folderID: FolderID? {
        switch self {
        case .inPlace: nil
        case let .folder(id, _): id
        }
    }

    public var isDated: Bool {
        switch self {
        case .inPlace: false
        case let .folder(_, isDated): isDated
        }
    }

    /// The same setting with its dated wrapper turned on or off. Filing in place
    /// has no wrapper to turn on: a dated folder inside the folder being tidied
    /// is the archive sweep, which is its own rule.
    public func settingDated(_ isDated: Bool) -> DestinationSetting {
        switch self {
        case .inPlace: .inPlace
        case let .folder(id, _): .folder(id: id, isDated: isDated)
        }
    }

    /// The wrapper directory this setting puts above every category folder, or
    /// "" for none.
    ///
    /// Written the way `RenameStyle` writes its stamps — fixed digits on the
    /// Gregorian calendar, in the given calendar's time zone, never a localised
    /// date. Folder names on disk stay English so that changing the app's
    /// language cannot scatter a user's files across two sets of folders.
    public func wrapperDirectory(on date: Date, calendar: Calendar = .current) -> String {
        guard isDated else { return "" }
        return Self.datedWrapperDirectory(on: date, calendar: calendar)
    }

    /// The wrapper a dated destination uses on a given day.
    ///
    /// Separate from the setting because the day is not: anything that holds on
    /// to a computed wrapper is holding yesterday's the moment midnight passes,
    /// and it has to be able to work out today's without a `DestinationSetting`
    /// to hand.
    public static func datedWrapperDirectory(
        on date: Date,
        calendar: Calendar = .current
    ) -> String {
        // The day in the given calendar's zone, counted on the Gregorian
        // calendar whichever one the user's region uses — the same stamp
        // `RenameStyle` writes, for the same reasons.
        let parts = calendar.gregorianInSameTimeZone.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return "" }
        return String(format: "Sorted %04d-%02d-%02d", year, month, day)
    }
}
