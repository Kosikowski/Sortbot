internal import Foundation

/// The filename patterns that mark a file as a screenshot.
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
    static let fallback = ["screenshot*", "screen shot*", "zrzut ekranu*"]

    static var resourceIsPresent: Bool {
        Bundle.module.url(forResource: "ScreenshotPatterns", withExtension: "json") != nil
    }

    static func patternsByLanguage() -> [String: [String]]? {
        guard let url = Bundle.module.url(forResource: "ScreenshotPatterns", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(PatternFile.self, from: data)
        else { return nil }
        return file.patternsByLanguage
    }

    private static func load() -> [String] {
        guard let byLanguage = patternsByLanguage() else { return fallback }

        // Sorted so the rule's condition is stable between runs: an unordered
        // dictionary would otherwise reshuffle it, and a rule that changes shape
        // for no reason is a rule nobody can diff.
        let patterns = byLanguage.values.flatMap { $0 }.map { $0.lowercased() }
        return patterns.isEmpty ? fallback : Set(patterns).sorted()
    }

    private struct PatternFile: Decodable {
        let patternsByLanguage: [String: [String]]
    }
}
