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
