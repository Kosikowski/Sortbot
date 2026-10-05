import os

/// Where the composition root says what it could not do.
///
/// Sparing, and only where an error would otherwise become silence: nothing in
/// the app is watching for a destination folder that has gone missing, and
/// without a line here the app would simply stop watching without a word.
///
/// Following the house rule, these lines carry no path, no file name, and
/// nothing read out of a folder.
enum AppLog {
    static let watching = Logger(subsystem: subsystem, category: "Watching")
    static let purchases = Logger(subsystem: subsystem, category: "Purchases")
    static let drops = Logger(subsystem: subsystem, category: "Drops")

    private static let subsystem = "com.mateuszkosikowski.Sortbot"
}
