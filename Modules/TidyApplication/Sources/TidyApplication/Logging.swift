internal import os

/// Where this module says what it could not do.
///
/// Sparing on purpose, and only where an error would otherwise become silence:
/// a background refresh has nobody to tell, so without a line here a folder that
/// stopped being readable looks exactly like a folder where nothing happens.
///
/// Following the house rule, these lines carry an error's domain and code and
/// nothing else — never a path, a file name, or anything read out of a folder.
enum ApplicationLog {
    static let watch = Logger(subsystem: subsystem, category: "FolderWatchService")
    static let rules = Logger(subsystem: subsystem, category: "Rules")
    static let journal = Logger(subsystem: subsystem, category: "Journal")
    static let suggestions = Logger(subsystem: subsystem, category: "CategorySuggestionService")
    static let comparison = Logger(subsystem: subsystem, category: "ClashComparisonService")

    private static let subsystem = "com.mateuszkosikowski.Sortbot.TidyApplication"
}
