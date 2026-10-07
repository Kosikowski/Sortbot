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
    /// Files moved back that the user then told the app to forget, and when.
    ///
    /// Forgetting has to outlast the evidence. A file is judged moved back from
    /// the journal — a tidy took it from here, and the copy it filed is gone —
    /// and that evidence is still there after a Forget, so the very next read
    /// learnt the file again and Forget did nothing. Tidies from before the
    /// moment are no longer evidence for it; one after, that moves it again
    /// and finds it dragged back again, is new evidence and counts.
    public var forgottenReturns: [String: Date]

    public static let disabled = WatchPolicy()

    /// Three days is the longest offered: beyond that a "watched" folder stops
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
        learnedExceptions: Set<String> = [],
        forgottenReturns: [String: Date] = [:]
    ) {
        self.isEnabled = isEnabled
        self.gracePeriodSeconds = gracePeriodSeconds
        self.learnedExceptions = learnedExceptions
        self.forgottenReturns = forgottenReturns
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, gracePeriodSeconds, learnedExceptions, forgottenReturns
    }

    /// Written by hand so a key added later defaults instead of failing the
    /// decode, and the settings file with it.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let disabled = WatchPolicy.disabled
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? disabled.isEnabled
        gracePeriodSeconds = try container.decodeIfPresent(Int.self, forKey: .gracePeriodSeconds)
            ?? disabled.gracePeriodSeconds
        learnedExceptions = try container.decodeIfPresent(Set<String>.self, forKey: .learnedExceptions) ?? []
        forgottenReturns = try container.decodeIfPresent([String: Date].self, forKey: .forgottenReturns) ?? [:]
    }

    /// Why this folder's watch leaves the file where it is, or `nil` when
    /// nothing about watching holds it back.
    ///
    /// Asked by the planner for every file a rule would move, so the grace
    /// period and the files the user moved back decide what a tidy *moves* —
    /// not merely what the menu bar counts. A watch that only changed the count
    /// would badge "3 files ready" over a preview that moves thirty, including
    /// the one downloaded a minute ago and the one dragged back yesterday.
    ///
    /// Nothing is held when watching is off: the grace period and the list of
    /// files moved back are shown in Settings only while it is on, and a hold
    /// nobody can see is a hold nobody can lift.
    ///
    /// A file with no known arrival time is held for good rather than guessed
    /// at: the safe assumption is the one that leaves it alone.
    public func hold(on candidate: FileCandidate, now: Date) -> WatchHold? {
        guard isEnabled else { return nil }
        if isException(candidate) { return .movedBack }

        guard let arrived = candidate.date(for: .added) else { return .settling(until: nil) }
        let settles = arrived.addingTimeInterval(TimeInterval(gracePeriodSeconds))
        // Settled at the boundary itself, so a grace period of nothing holds
        // nothing back. A clock that was wrong when the file landed can put its
        // arrival after now; it waits out its grace period from there.
        return settles <= now ? nil : .settling(until: settles)
    }

    public func isException(_ candidate: FileCandidate) -> Bool {
        learnedExceptions.contains(candidate.relativePath)
    }

    /// Remembers that the user put this file back where they wanted it.
    public mutating func learnException(_ relativePath: String) {
        learnedExceptions.insert(relativePath)
    }

    /// Lets the file be tidied again, and stops the tidies before `moment`
    /// from teaching that it was moved back.
    ///
    /// A path that was never learnt changes nothing: there is no evidence to
    /// set aside, and nothing on screen offered to forget it.
    public mutating func forgetException(_ relativePath: String, at moment: Date) {
        guard learnedExceptions.remove(relativePath) != nil else { return }
        forgottenReturns[relativePath] = max(moment, forgottenReturns[relativePath] ?? moment)
    }

    /// Whether a tidy performed at `performedAt` still counts as evidence
    /// that the file at `relativePath` was moved back.
    public func countsAsEvidence(_ relativePath: String, performedAt: Date) -> Bool {
        guard let forgotten = forgottenReturns[relativePath] else { return true }
        return performedAt > forgotten
    }
}

/// Why a watched folder leaves one file where it is.
public enum WatchHold: Hashable, Sendable {
    /// The user put it back after a tidy had moved it away.
    case movedBack
    /// Still inside the folder's grace period. `until` is the moment it
    /// settles, or `nil` when its arrival time is unknown and it is left alone
    /// for as long as the folder is watched.
    case settling(until: Date?)
}
