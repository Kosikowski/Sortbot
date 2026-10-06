import Foundation
import Testing
@testable import TidyDomain

/// What a watched folder's plan leaves alone: files still inside the grace
/// period, and files the user moved back. The plan is what the tidy runs, so
/// this is where the grace period's promise is actually kept.
@Suite("Planning a watched folder")
struct WatchedPlanningTests {
    private let planner = TidyPlanner()
    private let hour: TimeInterval = 3_600

    private func image(_ name: String, addedHoursAgo hours: Double) -> FileCandidate {
        Fixture.file(name, type: Fixture.UTI.png, added: Fixture.now.addingTimeInterval(-hours * hour))
    }

    private func watching(graceHours: Int = 24, movedBack: Set<String> = []) -> WatchPolicy {
        WatchPolicy(isEnabled: true, gracePeriodSeconds: graceHours * 3_600, learnedExceptions: movedBack)
    }

    private func plan(
        _ candidates: [FileCandidate],
        watch: WatchPolicy,
        accepted: [String: String] = [:],
        inventory: DestinationInventory = .empty
    ) -> TidyPlan {
        planner.makePlan(
            candidates: candidates,
            rules: RuleSet(),
            inventory: inventory,
            acceptedSuggestions: accepted,
            watch: watch,
            now: Fixture.now
        )
    }

    @Test("A file inside the grace period is not moved, and the plan says when it settles")
    func settlingFileIsHeldBack() throws {
        let result = plan([image("new.png", addedHoursAgo: 2), image("old.png", addedHoursAgo: 48)], watch: watching())

        #expect(result.movingEntries.map(\.candidate.name) == ["old.png"])
        let held = try #require(result.skipped.first)
        #expect(held.reason == .settling)
        #expect(held.settlesAt == Fixture.now.addingTimeInterval(22 * hour))
        #expect(result.operations().map(\.sourceRelativePath) == ["old.png"])
    }

    @Test("A file the user moved back is not moved, however long ago it arrived")
    func movedBackFileIsHeldBack() throws {
        let result = plan([image("kept.png", addedHoursAgo: 100)], watch: watching(movedBack: ["kept.png"]))

        #expect(result.movingEntries.isEmpty)
        let held = try #require(result.skipped.first)
        #expect(held.reason == .movedBack)
        #expect(held.settlesAt == nil)
    }

    @Test("An unwatched folder's plan moves everything, new files and moved-back ones alike")
    func unwatchedFolderHoldsNothing() {
        var off = watching(movedBack: ["kept.png"])
        off.isEnabled = false

        let result = plan([image("new.png", addedHoursAgo: 0), image("kept.png", addedHoursAgo: 100)], watch: off)

        #expect(result.movingEntries.count == 2)
        #expect(result.skipped.isEmpty)
    }

    /// The count of "still settling" is the count of moves still to come, so a
    /// file no rule wants must not be in it.
    @Test("A new file no rule would move stays unsorted rather than settling")
    func unsortedFilesAreNotSettling() {
        let stray = Fixture.file("notes.unknownext", added: Fixture.now)

        let result = plan([stray], watch: watching())

        #expect(result.unsorted.map(\.name) == ["notes.unknownext"])
        #expect(result.settlingEntries.isEmpty)
    }

    @Test("A new file on the ignore list is ignored, not settling")
    func excludedFilesAreNotSettling() {
        let result = planner.makePlan(
            candidates: [image("secret.png", addedHoursAgo: 0)],
            rules: RuleSet(),
            exclusions: ExclusionPolicy(ignoredRelativePaths: ["secret.png"]),
            watch: watching(),
            now: Fixture.now
        )

        #expect(result.skipped.map(\.reason) == [.excluded])
    }

    @Test("A new file already where it belongs is in place, not settling")
    func alreadyInPlaceWinsOverSettling() {
        // Only a scan that reaches into subfolders sees a file already filed.
        let result = planner.makePlan(
            candidates: [image("Images/photo.png", addedHoursAgo: 0)],
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true),
            watch: watching(),
            now: Fixture.now
        )

        #expect(result.skipped.map(\.reason) == [.alreadyInPlace])
    }

    /// The user looked at this one file and chose where it goes; no grace
    /// period overrules them.
    @Test("A suggestion accepted for a new file files it now")
    func acceptedSuggestionOverridesTheHold() {
        let result = plan(
            [image("receipt.png", addedHoursAgo: 0)],
            watch: watching(movedBack: []),
            accepted: ["receipt.png": "Finance"]
        )

        #expect(result.movingEntries.map(\.destinationRelativePath) == ["Finance/receipt.png"])
        #expect(result.skipped.isEmpty)
    }

    /// Held files take no names, so the files that do move are not numbered
    /// around a file that is staying put.
    @Test("A held file reserves no name at the destination")
    func heldFilesClaimNoNames() throws {
        let result = planner.makePlan(
            candidates: [
                image("photo.png", addedHoursAgo: 0),
                Fixture.file("Inbox/photo.png", type: Fixture.UTI.png, added: Fixture.daysAgo(5))
            ],
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true),
            watch: watching(),
            now: Fixture.now
        )

        let moved = try #require(result.movingEntries.first)
        #expect(moved.destinationRelativePath == "Images/photo.png")
        #expect(moved.conflict == nil)
    }

    @Test("The next settling is the earliest still to come")
    func nextSettlingIsTheEarliestInTheFuture() {
        let result = plan(
            [
                image("a.png", addedHoursAgo: 20),
                image("b.png", addedHoursAgo: 1),
                image("c.png", addedHoursAgo: 48)
            ],
            watch: watching()
        )

        #expect(result.settlingEntries.count == 2)
        #expect(result.nextSettling(after: Fixture.now) == Fixture.now.addingTimeInterval(4 * hour))
        // Moments already past are not waited for again.
        #expect(result.nextSettling(after: Fixture.now.addingTimeInterval(5 * hour)) == Fixture.now.addingTimeInterval(23 * hour))
        #expect(result.nextSettling(after: Fixture.now.addingTimeInterval(30 * hour)) == nil)
    }

    @Test("A file whose arrival is unknown never schedules a wake-up")
    func unknownArrivalHasNoSettlingMoment() {
        let mystery = FileCandidate(relativePath: "mystery.png", type: Fixture.UTI.png)

        let result = plan([mystery], watch: watching())

        #expect(result.settlingEntries.map(\.candidate.name) == ["mystery.png"])
        #expect(result.nextSettling(after: Fixture.now) == nil)
    }

    @Test("Only a settling entry carries a settling moment")
    func settlesAtBelongsToSettlingAlone() {
        let candidate = Fixture.file("a.png")

        #expect(SkippedEntry(candidate: candidate, reason: .excluded, settlesAt: Fixture.now).settlesAt == nil)
        #expect(SkippedEntry(candidate: candidate, reason: .settling, settlesAt: Fixture.now).settlesAt == Fixture.now)
        #expect(SkippedEntry(candidate: candidate, hold: .movedBack).reason == .movedBack)
        #expect(SkippedEntry(candidate: candidate, hold: .settling(until: nil)).settlesAt == nil)
    }

    @Test("A plan written before settling existed still decodes")
    func oldSkippedEntriesDecode() throws {
        let old = #"{"candidate":{"relativePath":"a.png","byteSize":0,"isPackage":false,"isDirectory":false,"isHidden":false,"isSymbolicLink":false,"tags":[],"cloudStatus":"local"},"reason":"dataless"}"#

        let decoded = try JSONDecoder().decode(SkippedEntry.self, from: Data(old.utf8))

        #expect(decoded.reason == .dataless)
        #expect(decoded.settlesAt == nil)
    }
}
