/// Shell-style glob matching (`*`, `?`) used by name conditions and the
/// exclusion patterns.
///
/// Hand-rolled rather than `fnmatch` so matching stays pure, case-insensitive by
/// our own rule, and identical across platforms and test runs.
public enum GlobPattern {
    public static func matches(pattern: String, name: String) -> Bool {
        let pattern = Array(pattern.lowercased())
        let name = Array(name.lowercased())

        var patternIndex = 0
        var nameIndex = 0
        var starIndex: Int?
        var matchIndex = 0

        while nameIndex < name.count {
            // The star first. Tested after literal equality, a `*` in the
            // pattern meeting a `*` in the name — legal in a macOS file name —
            // would be taken for an ordinary character and never recorded to
            // backtrack to, and "*.png" would not match "*foo.png".
            if patternIndex < pattern.count, pattern[patternIndex] == "*" {
                starIndex = patternIndex
                matchIndex = nameIndex
                patternIndex += 1
            } else if patternIndex < pattern.count,
                      pattern[patternIndex] == "?" || pattern[patternIndex] == name[nameIndex] {
                patternIndex += 1
                nameIndex += 1
            } else if let star = starIndex {
                // Backtrack: let the last `*` swallow one more character.
                patternIndex = star + 1
                matchIndex += 1
                nameIndex = matchIndex
            } else {
                return false
            }
        }

        while patternIndex < pattern.count, pattern[patternIndex] == "*" {
            patternIndex += 1
        }
        return patternIndex == pattern.count
    }
}
