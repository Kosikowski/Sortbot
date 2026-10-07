import os

/// Where the composition root says what it could not do.
///
/// Sparing, and only where an error would otherwise become silence: nothing in
/// the app is watching for a destination folder that has gone missing, and
/// without a line here the app would simply stop watching without a word.
///
/// Following the house rule, these lines carry no path, no file name, and
/// nothing read out of a folder.
///
/// One line is not about a failure: `launch` says the app finished building
/// itself, which is what the smoke test waits for (scripts/smoke-test.sh) —
/// a launch that ended on the "can't start" alert never says it.
enum AppLog {
    static let launch = Logger(subsystem: subsystem, category: "Launch")
    static let watching = Logger(subsystem: subsystem, category: "Watching")
    static let purchases = Logger(subsystem: subsystem, category: "Purchases")
    static let drops = Logger(subsystem: subsystem, category: "Drops")

    private static let subsystem = "com.mateuszkosikowski.Sortbot"
}
