public import Foundation

/// The predicate vocabulary every rule is written in.
///
/// One algebra means the sentence builder, the shipped kinds and
/// natural-language rule compilation all produce the same evaluable value.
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
    /// An image less wide than this many pixels, as displayed. A file with no
    /// size to go on — not an image, unreadable, still in the cloud — is never
    /// narrower, wider, shorter or taller than anything, nor "not" any of
    /// them: see `evaluate(_:now:)`.
    case narrowerThan(pixels: Int)
    case widerThan(pixels: Int)
    case shorterThan(pixels: Int)
    case tallerThan(pixels: Int)
    case hasTag(String)
    case isPackage
    case all([FileCondition])
    case any([FileCondition])
    case not(FileCondition)

    /// Whether the file fits. A condition that cannot tell — a size clause
    /// about a file whose size is not known — does not fit, however it is
    /// combined: "not narrower than 800" claims no more files with no size
    /// than "narrower than 800" does. Everything else answers as it always has.
    public func evaluate(_ candidate: FileCandidate, now: Date) -> Bool {
        answer(for: candidate, now: now) ?? false
    }

    /// Yes, no, or `nil` for cannot tell — three answers, so a size nobody
    /// knows is not turned into "no" before a `.not` gets to it.
    ///
    /// The combinations are the usual ones for an unknown: all of them holds
    /// only if none fails and none is unknown, and fails as soon as one fails;
    /// any of them holds as soon as one holds, and fails only if every one
    /// fails; negation keeps an unknown unknown.
    func answer(for candidate: FileCandidate, now: Date) -> Bool? {
        switch self {
        case let .narrowerThan(pixels):
            return candidate.pixelSize.map { $0.width < pixels }
        case let .widerThan(pixels):
            return candidate.pixelSize.map { $0.width > pixels }
        case let .shorterThan(pixels):
            return candidate.pixelSize.map { $0.height < pixels }
        case let .tallerThan(pixels):
            return candidate.pixelSize.map { $0.height > pixels }

        case let .all(conditions):
            var unknown = false
            for condition in conditions {
                switch condition.answer(for: candidate, now: now) {
                case false?: return false
                case nil: unknown = true
                case true?: continue
                }
            }
            return unknown ? nil : true

        case let .any(conditions):
            var unknown = false
            for condition in conditions {
                switch condition.answer(for: candidate, now: now) {
                case true?: return true
                case nil: unknown = true
                case false?: continue
                }
            }
            return unknown ? nil : false

        case let .not(condition):
            return condition.answer(for: candidate, now: now).map { !$0 }

        // Named rather than `default`, so a condition added later has to say
        // which kind it is.
        case .conformsToType, .pathExtensionIn, .nameContains, .nameBeginsWith, .nameEndsWith,
             .nameMatchesGlob, .olderThan, .newerThan, .largerThan, .smallerThan, .hasTag, .isPackage:
            return knownAnswer(for: candidate, now: now)
        }
    }

    /// The conditions that always know their answer.
    private func knownAnswer(for candidate: FileCandidate, now: Date) -> Bool {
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

        // Answered above, three ways.
        case .narrowerThan, .widerThan, .shorterThan, .tallerThan, .all, .any, .not:
            answer(for: candidate, now: now) ?? false
        }
    }

    private static func seconds(_ days: Int) -> TimeInterval {
        TimeInterval(days) * 86_400
    }

    /// Whether this condition asks about an image's size anywhere in it, so
    /// the scan knows to read sizes — which costs a read of every image's
    /// header, and is not paid for a folder no rule measures.
    public var readsPixelSize: Bool {
        switch self {
        case .narrowerThan, .widerThan, .shorterThan, .tallerThan:
            true
        case let .all(conditions), let .any(conditions):
            conditions.contains(where: \.readsPixelSize)
        case let .not(condition):
            condition.readsPixelSize
        case .conformsToType, .pathExtensionIn, .nameContains, .nameBeginsWith, .nameEndsWith,
             .nameMatchesGlob, .olderThan, .newerThan, .largerThan, .smallerThan, .hasTag, .isPackage:
            false
        }
    }
}
