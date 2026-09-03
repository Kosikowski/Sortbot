public import Foundation

/// The predicate vocabulary shared by built-in categories and user rules.
///
/// Keeping one algebra for both means the sentence-builder UI, the built-in
/// categories, and (later) natural-language rule compilation all produce the
/// same evaluable value.
public indirect enum FileCondition: Hashable, Sendable, Codable {
    case conformsToType(String)
    case pathExtensionIn(Set<String>)
    case nameContains(String)
    /// Written out rather than compiled into a glob: a name the user types is
    /// text, and "report*" as a prefix means a name starting with those seven
    /// characters — not a name starting with "report" and then anything.
    case nameBeginsWith(String)
    case nameEndsWith(String)
    case nameMatchesGlob(String)
    case olderThan(days: Int, field: DateField)
    case newerThan(days: Int, field: DateField)
    case largerThan(bytes: Int64)
    case smallerThan(bytes: Int64)
    case hasTag(String)
    case isPackage
    case all([FileCondition])
    case any([FileCondition])
    case not(FileCondition)

    public func evaluate(_ candidate: FileCandidate, now: Date) -> Bool {
        switch self {
        case let .conformsToType(identifier):
            candidate.type?.conforms(to: identifier) ?? false

        case let .pathExtensionIn(extensions):
            !candidate.pathExtension.isEmpty
                && extensions.contains(candidate.pathExtension)

        case let .nameContains(fragment):
            !fragment.isEmpty
                && candidate.name.range(of: fragment, options: .caseInsensitive) != nil

        // Case-insensitive like every other name test here, and like the volume
        // these names live on.
        case let .nameBeginsWith(prefix):
            !prefix.isEmpty
                && candidate.name.range(
                    of: prefix,
                    options: [.caseInsensitive, .anchored]
                ) != nil

        case let .nameEndsWith(suffix):
            !suffix.isEmpty
                && candidate.name.range(
                    of: suffix,
                    options: [.caseInsensitive, .anchored, .backwards]
                ) != nil

        case let .nameMatchesGlob(pattern):
            GlobPattern.matches(pattern: pattern, name: candidate.name)

        case let .olderThan(days, field):
            candidate.date(for: field).map { now.timeIntervalSince($0) > Self.seconds(days) } ?? false

        case let .newerThan(days, field):
            candidate.date(for: field).map { now.timeIntervalSince($0) <= Self.seconds(days) } ?? false

        case let .largerThan(bytes):
            candidate.byteSize > bytes

        case let .smallerThan(bytes):
            candidate.byteSize < bytes

        case let .hasTag(tag):
            candidate.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }

        case .isPackage:
            candidate.isPackage

        case let .all(conditions):
            conditions.allSatisfy { $0.evaluate(candidate, now: now) }

        case let .any(conditions):
            conditions.contains { $0.evaluate(candidate, now: now) }

        case let .not(condition):
            !condition.evaluate(candidate, now: now)
        }
    }

    private static func seconds(_ days: Int) -> TimeInterval {
        TimeInterval(days) * 86_400
    }
}
