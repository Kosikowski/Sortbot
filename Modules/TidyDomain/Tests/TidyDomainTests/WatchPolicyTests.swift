import Foundation
import Testing
@testable import TidyDomain

@Suite("WatchPolicy")
struct WatchPolicyTests {
    private let hour = 60 * 60

    private func file(_ name: String, addedHoursAgo hours: Double) -> FileCandidate {
        FileCandidate(
            relativePath: name,
            createdAt: Fixture.now.addingTimeInterval(-hours * 3_600),
            addedAt: Fixture.now.addingTimeInterval(-hours * 3_600)
        )
    }

    @Test("A disabled policy claims nothing at all")
    func disabledClaimsNothing() {
        let policy = WatchPolicy.disabled
        let old = file("old.png", addedHoursAgo: 100)

        #expect(policy.eligible(from: [old], now: Fixture.now).isEmpty)
        #expect(policy.waiting(from: [old], now: Fixture.now).isEmpty)
    }

    @Test("A file is left alone until its grace period has passed")
    func gracePeriodIsRespected() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 24 * hour)
        let fresh = file("fresh.png", addedHoursAgo: 1)
        let old = file("old.png", addedHoursAgo: 48)

        let eligible = policy.eligible(from: [fresh, old], now: Fixture.now)
        let waiting = policy.waiting(from: [fresh, old], now: Fixture.now)

        #expect(eligible.map(\.name) == ["old.png"])
        #expect(waiting.map(\.name) == ["fresh.png"])
    }

    @Test("A file exactly at the boundary is eligible")
    func boundaryIsInclusive() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        let boundary = file("boundary.png", addedHoursAgo: 1)

        #expect(policy.eligible(from: [boundary], now: Fixture.now).count == 1)
    }

    @Test("A file with no known arrival time is treated as new, never swept")
    func unknownArrivalIsLeftAlone() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        let unknown = FileCandidate(relativePath: "mystery.png")

        #expect(policy.eligible(from: [unknown], now: Fixture.now).isEmpty)
        // It still shows as waiting, so the folder does not silently ignore it.
        #expect(policy.waiting(from: [unknown], now: Fixture.now).map(\.name) == ["mystery.png"])
    }

    @Test("A file the user pulled back is never claimed again")
    func learnedExceptionsAreHonoured() {
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        let rescued = file("rescued.png", addedHoursAgo: 100)

        policy.learnException("rescued.png")

        #expect(policy.eligible(from: [rescued], now: Fixture.now).isEmpty)
        // Nor does it linger in the waiting count, which would nag about a file
        // the user has already settled.
        #expect(policy.waiting(from: [rescued], now: Fixture.now).isEmpty)
        #expect(policy.isException(rescued))
    }

    @Test("An exception can be lifted again")
    func exceptionsCanBeForgotten() {
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        policy.learnException("rescued.png")

        policy.forgetException("rescued.png")

        #expect(policy.eligible(from: [file("rescued.png", addedHoursAgo: 5)], now: Fixture.now).count == 1)
    }

    @Test("Falls back to the creation date when the added date is unknown")
    func fallsBackToCreationDate() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        let candidate = FileCandidate(
            relativePath: "a.png",
            createdAt: Fixture.now.addingTimeInterval(-5 * 3_600),
            addedAt: nil
        )

        #expect(policy.eligible(from: [candidate], now: Fixture.now).count == 1)
    }

    /// Arrival times come from the file system, and a clock that was wrong
    /// when the file landed can put them after "now".
    @Test("A file that seems to arrive in the future waits rather than being swept")
    func futureArrivalWaits() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 0)
        let early = file("early.png", addedHoursAgo: -2)

        #expect(policy.eligible(from: [early], now: Fixture.now).isEmpty)
        #expect(policy.waiting(from: [early], now: Fixture.now).map(\.name) == ["early.png"])
    }

    @Test("With no grace period a file is fair game the moment it lands")
    func zeroGracePeriod() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 0)

        #expect(policy.eligible(from: [file("now.png", addedHoursAgo: 0)], now: Fixture.now).count == 1)
    }

    @Test(
        "Every file is either eligible or waiting, never both and never neither",
        arguments: [-1.0, 0, 0.5, 0.999, 1, 1.001, 48]
    )
    func eligibleAndWaitingPartitionTheFolder(hoursAgo: Double) {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        let candidate = file("a.png", addedHoursAgo: hoursAgo)

        let eligible = policy.eligible(from: [candidate], now: Fixture.now).count
        let waiting = policy.waiting(from: [candidate], now: Fixture.now).count

        #expect(eligible + waiting == 1)
    }

    @Test("An exception names one path, not every file of that name")
    func exceptionIsPathSpecific() {
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        policy.learnException("Inbox/photo.png")

        #expect(policy.isException(file("Inbox/photo.png", addedHoursAgo: 5)))
        #expect(!policy.isException(file("photo.png", addedHoursAgo: 5)))
        #expect(!policy.isException(file("Other/photo.png", addedHoursAgo: 5)))
    }

    @Test("Learning an exception twice, or forgetting one never learnt, changes nothing")
    func exceptionsAreIdempotent() {
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        policy.learnException("a.png")
        let once = policy

        policy.learnException("a.png")
        #expect(policy == once)

        policy.forgetException("never-learnt.png")
        #expect(policy == once)
    }

    @Test("The offered grace periods span an hour to three days")
    func offeredGracePeriods() {
        #expect(WatchPolicy.offeredGracePeriods.first == 60 * 60)
        #expect(WatchPolicy.offeredGracePeriods.last == 3 * 24 * 60 * 60)
        #expect(WatchPolicy.offeredGracePeriods == WatchPolicy.offeredGracePeriods.sorted())
    }

    @Test("Policies round-trip through Codable so watching survives a relaunch")
    func codableRoundTrip() throws {
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 6 * hour)
        policy.learnException("kept.png")

        let data = try JSONEncoder().encode(policy)
        let decoded = try JSONDecoder().decode(WatchPolicy.self, from: data)

        #expect(decoded == policy)
    }
}
