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

    private func hold(_ policy: WatchPolicy, _ candidate: FileCandidate) -> WatchHold? {
        policy.hold(on: candidate, now: Fixture.now)
    }

    @Test("A disabled policy holds nothing back, not even a file the user moved back")
    func disabledHoldsNothing() {
        var policy = WatchPolicy.disabled
        policy.learnException("rescued.png")

        #expect(hold(policy, file("new.png", addedHoursAgo: 0)) == nil)
        #expect(hold(policy, file("rescued.png", addedHoursAgo: 100)) == nil)
    }

    @Test("A file is left alone until its grace period has passed, and says until when")
    func gracePeriodIsRespected() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 24 * hour)

        #expect(hold(policy, file("fresh.png", addedHoursAgo: 1)) == .settling(until: Fixture.now.addingTimeInterval(23 * 3_600)))
        #expect(hold(policy, file("old.png", addedHoursAgo: 48)) == nil)
    }

    @Test("A file exactly at the boundary has settled")
    func boundaryIsInclusive() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)

        #expect(hold(policy, file("boundary.png", addedHoursAgo: 1)) == nil)
    }

    @Test("A file with no known arrival time is held for good, never swept")
    func unknownArrivalIsLeftAlone() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        let unknown = FileCandidate(relativePath: "mystery.png")

        #expect(hold(policy, unknown) == .settling(until: nil))
    }

    @Test("A file the user pulled back is held back whatever its age")
    func learnedExceptionsAreHonoured() {
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        policy.learnException("rescued.png")

        #expect(hold(policy, file("rescued.png", addedHoursAgo: 100)) == .movedBack)
        // Moved back outranks settling: the user has already decided about it,
        // and counting it as "still settling" would nag about a settled file.
        #expect(hold(policy, file("rescued.png", addedHoursAgo: 0)) == .movedBack)
        #expect(policy.isException(file("rescued.png", addedHoursAgo: 100)))
    }

    @Test("An exception can be lifted again")
    func exceptionsCanBeForgotten() {
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        policy.learnException("rescued.png")

        policy.forgetException("rescued.png", at: Date(timeIntervalSince1970: 0))

        #expect(hold(policy, file("rescued.png", addedHoursAgo: 5)) == nil)
    }

    @Test("Falls back to the creation date when the added date is unknown")
    func fallsBackToCreationDate() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        let old = FileCandidate(relativePath: "a.png", createdAt: Fixture.now.addingTimeInterval(-5 * 3_600))
        let new = FileCandidate(relativePath: "b.png", createdAt: Fixture.now.addingTimeInterval(-60))

        #expect(hold(policy, old) == nil)
        #expect(hold(policy, new) == .settling(until: Fixture.now.addingTimeInterval(3_540)))
    }

    /// Arrival times come from the file system, and a clock that was wrong
    /// when the file landed can put them after "now".
    @Test("A file that seems to arrive in the future waits out its grace period from there")
    func futureArrivalWaits() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 0)

        #expect(hold(policy, file("early.png", addedHoursAgo: -2)) == .settling(until: Fixture.now.addingTimeInterval(2 * 3_600)))
    }

    @Test("With no grace period a file is fair game the moment it lands")
    func zeroGracePeriod() {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 0)

        #expect(hold(policy, file("now.png", addedHoursAgo: 0)) == nil)
    }

    @Test(
        "A held file settles exactly a grace period after it arrived",
        arguments: [-1.0, 0, 0.5, 0.999, 1, 1.001, 48]
    )
    func settlesAGracePeriodAfterArriving(hoursAgo: Double) throws {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        let candidate = file("a.png", addedHoursAgo: hoursAgo)
        let settles = try #require(candidate.addedAt).addingTimeInterval(3_600)

        #expect(hold(policy, candidate) == (settles > Fixture.now ? .settling(until: settles) : nil))
    }

    @Test("An exception names one path, not every file of that name")
    func exceptionIsPathSpecific() {
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: hour)
        policy.learnException("Inbox/photo.png")

        #expect(policy.isException(file("Inbox/photo.png", addedHoursAgo: 5)))
        #expect(hold(policy, file("photo.png", addedHoursAgo: 5)) == nil)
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

        policy.forgetException("never-learnt.png", at: Date(timeIntervalSince1970: 0))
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
