import Foundation
import Testing
@testable import TidyDomain

@Suite("ProjectFolderPolicy")
struct ProjectFolderPolicyTests {
    private func project(_ name: String) -> FileCandidate {
        Fixture.file(name, isPackage: true, isDirectory: true)
    }

    @Test("An Xcode project in the folder earns a caution, and names itself")
    func projectIsNoticed() {
        let caution = ProjectFolderPolicy.caution(for: [
            Fixture.file("notes.txt", type: Fixture.UTI.plainText),
            project("TidyFolder.xcodeproj")
        ])

        #expect(caution == .holdsAProject(name: "TidyFolder.xcodeproj"))
    }

    @Test("A workspace counts too — it is the same folder for the same reason")
    func workspaceIsNoticed() {
        let caution = ProjectFolderPolicy.caution(for: [project("App.xcworkspace")])

        #expect(caution == .holdsAProject(name: "App.xcworkspace"))
    }

    @Test("An ordinary folder earns nothing")
    func ordinaryFolderIsQuiet() {
        let caution = ProjectFolderPolicy.caution(for: [
            Fixture.file("notes.txt", type: Fixture.UTI.plainText),
            Fixture.file("photo.png", type: Fixture.UTI.png)
        ])

        #expect(caution == nil)
    }

    @Test("A project nested inside the folder is not what the user is rearranging")
    func nestedProjectIsIgnored() {
        let caution = ProjectFolderPolicy.caution(for: [
            project("Work/Side/TidyFolder.xcodeproj")
        ])

        // Warning about it would be exactly the noise that stops a warning
        // meaning anything.
        #expect(caution == nil)
    }

    @Test("The extension is matched however it is cased")
    func matchIsCaseInsensitive() {
        #expect(ProjectFolderPolicy.caution(for: [project("App.XcodeProj")]) != nil)
    }

    @Test("A file merely named like a project is not one")
    func aSimilarNameIsNotAProject() {
        // The extension is the marker; "xcodeproj" in the middle of a name is
        // just a name.
        #expect(ProjectFolderPolicy.caution(for: [
            Fixture.file("about-xcodeproj-files.txt", type: Fixture.UTI.plainText)
        ]) == nil)
    }

    @Test("The first project in a stable order is named, so the caution does not flicker")
    func namingIsStable() {
        let candidates = [project("A.xcodeproj"), project("B.xcodeproj")]

        #expect(ProjectFolderPolicy.caution(for: candidates) == .holdsAProject(name: "A.xcodeproj"))
    }
}

@Suite("TidyPlanner — cautions")
struct PlannerCautionTests {
    private let planner = TidyPlanner()

    private func plan(_ candidates: [FileCandidate], options: TidyOptions = .standard) -> TidyPlan {
        planner.makePlan(
            candidates: candidates,
            rules: RuleSet(),
            options: options,
            now: Fixture.now
        )
    }

    @Test("A plan for a project folder carries the caution")
    func planCarriesTheCaution() {
        let result = plan([
            Fixture.file("notes.txt", type: Fixture.UTI.plainText),
            Fixture.file("TidyFolder.xcodeproj", isPackage: true, isDirectory: true)
        ])

        #expect(result.cautions == [.holdsAProject(name: "TidyFolder.xcodeproj")])
        // A caution, not a refusal: the plan still does its work.
        #expect(result.movingCount == 1)
    }

    @Test("The project itself is not moved, and still earns its caution")
    func theProjectIsNoticedThoughItIsNotEligible() {
        // Packages are not eligible to move with the default options, so they
        // never reach the plan's own entries — which is why the caution is drawn
        // from the scan's candidates rather than from the plan.
        let result = plan([Fixture.file("App.xcodeproj", isPackage: true, isDirectory: true)])

        #expect(result.cautions == [.holdsAProject(name: "App.xcodeproj")])
        #expect(result.movingCount == 0)
    }

    @Test("An ordinary folder's plan carries no cautions")
    func ordinaryPlanIsQuiet() {
        let result = plan([Fixture.file("photo.png", type: Fixture.UTI.png)])

        #expect(result.cautions.isEmpty)
    }
}

@Suite("A folder the scan could only partly read")
struct UnreadableCautionTests {
    private let now = Date(timeIntervalSince1970: 1_756_000_000)

    @Test("What could not be read is carried into the plan as a caution")
    func unreadableItemsBecomeACaution() {
        let plan = TidyPlanner().makePlan(
            candidates: [FileCandidate(relativePath: "photo.png")],
            rules: RuleSet(),
            unreadableItems: ["Locked", "Private"],
            now: now
        )

        // The plan is an account of the rest of the folder. Saying so is what
        // keeps it from passing as an account of all of it — and it is said
        // rather than refused, so a single unreadable file no longer makes the
        // whole folder untidyable.
        #expect(plan.cautions.contains(.couldNotReadEverything(names: ["Locked", "Private"])))
    }

    @Test("A folder that read cleanly carries no such caution")
    func nothingUnreadableMeansNoCaution() {
        let plan = TidyPlanner().makePlan(
            candidates: [FileCandidate(relativePath: "photo.png")],
            rules: RuleSet(),
            now: now
        )

        #expect(!plan.cautions.contains { caution in
            if case .couldNotReadEverything = caution { return true }
            return false
        })
    }

    @Test("The plan itself still describes everything the scan did see")
    func therestOfTheFolderIsStillPlanned() {
        let plan = TidyPlanner().makePlan(
            candidates: [FileCandidate(relativePath: "photo.png", type: Fixture.UTI.png)],
            rules: RuleSet(),
            unreadableItems: ["Locked"],
            now: now
        )

        #expect(plan.movingCount == 1)
    }

    @Test("Both cautions can stand at once, because both facts can be true")
    func cautionsAccumulate() {
        let plan = TidyPlanner().makePlan(
            candidates: [
                FileCandidate(relativePath: "App.xcodeproj", isPackage: true),
                FileCandidate(relativePath: "photo.png")
            ],
            rules: RuleSet(),
            unreadableItems: ["Locked"],
            now: now
        )

        #expect(plan.cautions.count == 2)
    }
}
