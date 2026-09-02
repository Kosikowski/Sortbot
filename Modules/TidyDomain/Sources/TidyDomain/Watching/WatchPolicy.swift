public import Foundation

/// When a watched folder's new files become fair game.
///
/// The grace period is the whole point: a file that has just landed is usually
/// still being worked with, and sweeping it away the instant it appears is what
/// makes automatic organisers feel like they are fighting you.
public struct WatchPolicy: Hashable, Sendable, Codable {
    public var isEnabled: Bool
    /// How long a file is left alone after it arrives.
    public var gracePeriodSeconds: Int
    /// Files the user pulled back out of a category folder. Dragging something
    /// back is a clear instruction, so it is remembered rather than re-applied.
    public var learnedExceptions: Set<String>

    public static let disabled = WatchPolicy()

    /// A day is the longest offered: beyond that a "watched" folder stops
    /// feeling watched at all.
    public static let offeredGracePeriods: [Int] = [
        60 * 60,
        6 * 60 * 60,
        24 * 60 * 60,
        3 * 24 * 60 * 60
    ]

    public init(
        isEnabled: Bool = false,
        gracePeriodSeconds: Int = 24 * 60 * 60,
        learnedExceptions: Set<String> = []
    ) {
        self.isEnabled = isEnabled
        self.gracePeriodSeconds = gracePeriodSeconds
        self.learnedExceptions = learnedExceptions
    }

    /// Files old enough to be swept, with anything the user has rescued left out.
    ///
    /// A file with no known arrival time is treated as new rather than old: the
    /// safe assumption is the one that leaves it alone.
    public func eligible(from candidates: [FileCandidate], now: Date) -> [FileCandidate] {
        guard isEnabled else { return [] }

        return candidates.filter { candidate in
            guard !isException(candidate) else { return false }
            guard let arrived = candidate.date(for: .added) else { return false }
            return now.timeIntervalSince(arrived) >= TimeInterval(gracePeriodSeconds)
        }
    }

    /// Files that will become eligible later, so a folder can say "34 waiting"
    /// rather than pretending there is nothing to do.
    public func waiting(from candidates: [FileCandidate], now: Date) -> [FileCandidate] {
        guard isEnabled else { return [] }

        return candidates.filter { candidate in
            guard !isException(candidate) else { return false }
            guard let arrived = candidate.date(for: .added) else { return true }
            return now.timeIntervalSince(arrived) < TimeInterval(gracePeriodSeconds)
        }
    }

    public func isException(_ candidate: FileCandidate) -> Bool {
        learnedExceptions.contains(candidate.relativePath)
    }

    /// Remembers that the user put this file back where they wanted it.
    public mutating func learnException(_ relativePath: String) {
        learnedExceptions.insert(relativePath)
    }

    public mutating func forgetException(_ relativePath: String) {
        learnedExceptions.remove(relativePath)
    }
}
