internal import os

/// Where this module says what went wrong.
///
/// Sparing on purpose. The module's habit is to say nothing when it has no
/// opinion, and a line per file would bury the one that matters; only the places
/// that turn an error into silence write here. They write the error's domain and
/// code and nothing else — never a file name, a path, or a word read out of a
/// document.
enum IntelligenceLog {
    static let vision = Logger(subsystem: subsystem, category: "VisionTextExtractor")
    static let model = Logger(subsystem: subsystem, category: "FoundationModels")

    private static let subsystem = "com.mateuszkosikowski.TidyFolder.TidyIntelligence"
}
