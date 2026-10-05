import Foundation
import Testing
import TidyDomain
@testable import TidyApplication

@Suite("Reading image sizes only when a rule asks")
struct ScanReadsPixelSizesTests {
    private func coordinator(_ scanner: ScannerStub) -> TidyCoordinator {
        TidyCoordinator(
            scanner: scanner,
            mover: MoverSpy(),
            journal: JournalSpy(),
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
    }

    private func rule(_ condition: FileCondition, enabled: Bool = true) -> TidyRule {
        TidyRule(
            id: RuleID("custom.sized"), name: "Sized", destinationSubpath: "Sized",
            condition: condition, isEnabled: enabled
        )
    }

    private func scanned(with rules: RuleSet) async throws -> ScanRequest {
        let scanner = ScannerStub()
        _ = try await coordinator(scanner).preview(folder: TestFixture.folder(), rules: rules)
        return try #require(scanner.requests.first)
    }

    @Test("A folder whose rules ask about size has sizes read")
    func sizeRuleReadsSizes() async throws {
        let request = try await scanned(with: RuleSet(custom: [rule(.narrowerThan(pixels: 800))], builtIn: []))

        #expect(request.readsPixelSizes)
    }

    @Test("A size clause inside a group still has sizes read")
    func nestedSizeClause() async throws {
        let nested = rule(.all([.conformsToType("public.image"), .any([.nameContains("x"), .tallerThan(pixels: 10)])]))
        let request = try await scanned(with: RuleSet(custom: [nested], builtIn: []))

        #expect(request.readsPixelSizes)
    }

    @Test("A folder whose rules never ask about size is not slowed by reading them")
    func noSizeRuleReadsNothing() async throws {
        let request = try await scanned(with: RuleSet(custom: KindRules.editableRules, builtIn: []))

        #expect(!request.readsPixelSizes)
    }

    @Test("A size rule that is switched off reads nothing")
    func switchedOffSizeRuleReadsNothing() async throws {
        let request = try await scanned(with: RuleSet(custom: [rule(.widerThan(pixels: 1), enabled: false)], builtIn: []))

        #expect(!request.readsPixelSizes)
    }

    @Test("Without a size rule, an image's size does not change where it goes")
    func plansStillUseTheKinds() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("tiny.png", type: TestFixture.png).withPixelSize(PixelSize(width: 10, height: 10))
        ])
        let plan = try await coordinator(scanner).preview(
            folder: TestFixture.folder(),
            rules: RuleSet(custom: KindRules.editableRules, builtIn: [])
        )

        #expect(plan.allEntries.map(\.destinationRelativePath) == ["Images/tiny.png"])
    }
}

@Suite("A suggested size is kept only when it was typed")
struct SuggestionPixelGroundingTests {
    @Test("Smaller than 800x600 keeps both numbers, however the times sign is written", arguments: [
        "Put all images with resolution lower than 800x600 to Miniatures",
        "images smaller than 800×600 into Miniatures",
        "pictures under 800 x 600 px go to Miniatures",
        "images narrower than 800px and shorter than 600px to Miniatures"
    ])
    func bothSidesKept(request: String) {
        let suggestion = RuleSuggestion(
            fileKind: "image", narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Miniatures"
        ).grounded(in: request)

        #expect(suggestion.narrowerThanPixels == 800)
        #expect(suggestion.shorterThanPixels == 600)
        #expect(suggestion.hasAnyCondition)
    }

    @Test("A number the person never typed is dropped, one side at a time")
    func inventedNumbersDropped() {
        let suggestion = RuleSuggestion(
            narrowerThanPixels: 800, widerThanPixels: 100, shorterThanPixels: 600, tallerThanPixels: 1_080,
            destination: "Small"
        ).grounded(in: "images narrower than 800 pixels to Small")

        #expect(suggestion.narrowerThanPixels == 800)
        #expect(suggestion.widerThanPixels == nil)
        #expect(suggestion.shorterThanPixels == nil)
        #expect(suggestion.tallerThanPixels == nil)
    }

    @Test("A number that only names the folder is not a size")
    func folderNumberIsNotEvidence() {
        let suggestion = RuleSuggestion(widerThanPixels: 2_048, destination: "Wallpapers 2048")
            .grounded(in: "big pictures wider than average to Wallpapers 2048")

        #expect(suggestion.widerThanPixels == nil)
    }

    /// The hallucination grounding exists to stop: a model asked about age
    /// fills a pixel field with the one number it was shown.
    @Test("A number that belongs to days, megabytes or a percentage is not a size", arguments: [
        ("screenshots older than 30 days to Old", 30),
        ("PDFs over 10 MB go to Big", 10),
        ("anything bigger than 1.5 GB to Huge", 5),
        ("downloads from the last 2 weeks to Recent", 2),
        ("files 50% compressed to Squeezed", 50),
        ("zrzuty starsze niż 30 dni do Stare", 30)
    ])
    func otherUnitsAreNotSizes(request: String, number: Int) {
        let suggestion = RuleSuggestion(
            narrowerThanPixels: number, widerThanPixels: number,
            shorterThanPixels: number, tallerThanPixels: number,
            destination: "X"
        ).grounded(in: request)

        #expect(suggestion.narrowerThanPixels == nil, "\(request)")
        #expect(suggestion.widerThanPixels == nil)
        #expect(suggestion.shorterThanPixels == nil)
        #expect(suggestion.tallerThanPixels == nil)
    }

    @Test("A number with no word about size near it is not a size")
    func noSizeWordingKeepsNothing() {
        let suggestion = RuleSuggestion(narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Batch")
            .grounded(in: "move the 800 photos and the 600 scans to Batch")

        #expect(suggestion.narrowerThanPixels == nil)
        #expect(suggestion.shorterThanPixels == nil)
    }

    @Test("Wording about one side keeps that side's limit, not the other's")
    func sideWording() {
        let width = RuleSuggestion(narrowerThanPixels: 800, tallerThanPixels: 800, destination: "Thin")
            .grounded(in: "images narrower than 800 to Thin")
        #expect(width.narrowerThanPixels == 800)
        #expect(width.tallerThanPixels == nil)

        let height = RuleSuggestion(widerThanPixels: 1_080, tallerThanPixels: 1_080, destination: "Tall")
            .grounded(in: "pictures taller than 1080 to Tall")
        #expect(height.tallerThanPixels == 1_080)
        #expect(height.widerThanPixels == nil)
    }

    @Test("Pixels or a resolution speak for both sides")
    func genericWording() {
        for request in ["under 800 by 600 pixels to Small", "resolution below 800 and 600 to Small", "under 800 x 600 to Small"] {
            let suggestion = RuleSuggestion(narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Small")
                .grounded(in: request)
            #expect(suggestion.narrowerThanPixels == 800, "\(request)")
            #expect(suggestion.shorterThanPixels == 600, "\(request)")
        }
    }

    @Test("A size and an age in one request keep each where it belongs")
    func sizeBesideAge() {
        let suggestion = RuleSuggestion(
            olderThanDays: 30, narrowerThanPixels: 800, shorterThanPixels: 30, destination: "Old thumbs"
        ).grounded(in: "thumbnails narrower than 800 px older than 30 days to Old thumbs")

        #expect(suggestion.narrowerThanPixels == 800)
        #expect(suggestion.shorterThanPixels == nil, "30 is the age")
        #expect(suggestion.olderThanDays == 30)
    }

    @Test("Polish wording about sides is read too")
    func polishSides() {
        let suggestion = RuleSuggestion(narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Miniatury")
            .grounded(in: "obrazy węższe niż 800 i niższe niż 600 do Miniatury")

        #expect(suggestion.narrowerThanPixels == 800)
        #expect(suggestion.shorterThanPixels == 600)
    }

    @Test("A zero or negative size is not a size")
    func nonPositiveDropped() {
        let suggestion = RuleSuggestion(narrowerThanPixels: 0, tallerThanPixels: -5, destination: "X")
            .grounded(in: "images 0 and -5 to X")

        #expect(suggestion.narrowerThanPixels == nil)
        #expect(suggestion.tallerThanPixels == nil)
        #expect(!suggestion.hasAnyCondition)
    }

    @Test("Any one size limit alone is a condition")
    func eachLimitCounts() {
        #expect(RuleSuggestion(narrowerThanPixels: 1, destination: "A").hasAnyCondition)
        #expect(RuleSuggestion(widerThanPixels: 1, destination: "A").hasAnyCondition)
        #expect(RuleSuggestion(shorterThanPixels: 1, destination: "A").hasAnyCondition)
        #expect(RuleSuggestion(tallerThanPixels: 1, destination: "A").hasAnyCondition)
    }

    @Test("Numbers are read as written, grouped in thousands or run into letters")
    func numbersInText() {
        #expect(RuleSuggestion.numbers(in: "800x600") == [800, 600])
        #expect(RuleSuggestion.numbers(in: "wider than 1,920 px") == [1, 920, 1_920])
        #expect(RuleSuggestion.numbers(in: "szersze niż 1.920 px").contains(1_920), "a dot groups thousands in Polish")
        #expect(!RuleSuggestion.numbers(in: "in 2023 100 photos").contains(23_100), "a group starts at the start of a number")
        #expect(RuleSuggestion.numbers(in: "in 2023 100 photos") == [2_023, 100])
        #expect(!RuleSuggestion.numbers(in: "version 1.5").contains(15))
        #expect(RuleSuggestion.numbers(in: "szersze niż 1\u{00A0}920 px").contains(1_920))
        #expect(RuleSuggestion.numbers(in: "800px, 600px") == [800, 600])
        #expect(RuleSuggestion.numbers(in: "no numbers here").isEmpty)
        #expect(RuleSuggestion.numbers(in: "4K is 3840 wide").contains(3_840))
    }

    @Test("At least and at most keep the one-step limit their strictness needs")
    func inclusivePhrasing() {
        let atLeast = RuleSuggestion(widerThanPixels: 1_919, tallerThanPixels: 1_079, destination: "Wallpapers")
            .grounded(in: "images at least 1920x1080 to Wallpapers")
        #expect(atLeast.widerThanPixels == 1_919)
        #expect(atLeast.tallerThanPixels == 1_079)

        let atMost = RuleSuggestion(narrowerThanPixels: 801, shorterThanPixels: 601, destination: "Small")
            .grounded(in: "images at most 800 x 600 px to Small")
        #expect(atMost.narrowerThanPixels == 801)
        #expect(atMost.shorterThanPixels == 601)
    }

    @Test("Only one step, and only the way the limit points")
    func inclusiveStepIsNarrow() {
        let wrongWay = RuleSuggestion(
            narrowerThanPixels: 1_919, widerThanPixels: 1_921, shorterThanPixels: 1_078, tallerThanPixels: 1_078,
            destination: "X"
        ).grounded(in: "1920x1080 pictures to X")

        // Narrower than 1919 is not "at most 1920", wider than 1921 is not "at
        // least 1920", and 1078 is two steps from anything typed.
        #expect(wrongWay.narrowerThanPixels == nil)
        #expect(wrongWay.widerThanPixels == nil)
        #expect(wrongWay.shorterThanPixels == nil)
        #expect(wrongWay.tallerThanPixels == nil)
    }

    @Test("A resolution written with by, na, x, × or * is a resolution", arguments: [
        ("smaller than 800 by 600 to Small", "Small"),
        ("mniejsze niż 800 na 600 do Małe", "Małe"),
        ("smaller than 800x600 to Small", "Small"),
        ("smaller than 800 × 600 to Small", "Small"),
        ("smaller than 800*600 to Small", "Small"),
        ("Put all images with resolution lower than 800x600 to Miniatures folder.", "Miniatures")
    ])
    func resolutionSpellings(request: String, destination: String) {
        let suggestion = RuleSuggestion(narrowerThanPixels: 800, shorterThanPixels: 600, destination: destination)
            .grounded(in: request)

        #expect(suggestion.narrowerThanPixels == 800, "\(request)")
        #expect(suggestion.shorterThanPixels == 600, "\(request)")
    }

    /// The rule that would match nothing: narrower than 800 and wider than
    /// 800 together. Only the way the request points is kept.
    @Test("A limit pointing the other way from the request is dropped")
    func directionIsGrounded() {
        let smaller = RuleSuggestion(
            narrowerThanPixels: 800, widerThanPixels: 800, shorterThanPixels: 600, tallerThanPixels: 600,
            destination: "Small"
        ).grounded(in: "smaller than 800x600 to Small")
        #expect(smaller.narrowerThanPixels == 800)
        #expect(smaller.shorterThanPixels == 600)
        #expect(smaller.widerThanPixels == nil)
        #expect(smaller.tallerThanPixels == nil)

        let wider = RuleSuggestion(narrowerThanPixels: 800, widerThanPixels: 800, destination: "Wide")
            .grounded(in: "wider than 800 px to Wide")
        #expect(wider.widerThanPixels == 800)
        #expect(wider.narrowerThanPixels == nil)

        let larger = RuleSuggestion(
            narrowerThanPixels: 1_920, widerThanPixels: 1_920, shorterThanPixels: 1_080, tallerThanPixels: 1_080,
            destination: "Big"
        ).grounded(in: "większe niż 1920 na 1080 do Big")
        #expect(larger.widerThanPixels == 1_920)
        #expect(larger.tallerThanPixels == 1_080)
        #expect(larger.narrowerThanPixels == nil)
        #expect(larger.shorterThanPixels == nil)
    }

    @Test("A size with no direction at all keeps no limit")
    func noDirectionKeepsNothing() {
        let suggestion = RuleSuggestion(narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Thumbs")
            .grounded(in: "pictures 800x600 to Thumbs")

        #expect(suggestion.narrowerThanPixels == nil)
        #expect(suggestion.shorterThanPixels == nil)
    }

    @Test("A side-and-way word names both: narrower, shorter, wider, taller")
    func sideAndWayWords() {
        let both = RuleSuggestion(
            narrowerThanPixels: 800, widerThanPixels: 100, shorterThanPixels: 600, tallerThanPixels: 50,
            destination: "Mixed"
        ).grounded(in: "images narrower than 800 and wider than 100, shorter than 600 and taller than 50 to Mixed")

        #expect(both.narrowerThanPixels == 800)
        #expect(both.widerThanPixels == 100)
        #expect(both.shorterThanPixels == 600)
        #expect(both.tallerThanPixels == 50)
    }

    @Test("A side word inside another word is not that side", arguments: [
        "install the bigger 800 apps worldwide to Apps",
        "overall more than 600 installers worldwide to Apps"
    ])
    func sideWordsAreWholeWords(request: String) {
        // A direction is there ("bigger", "more than"), and the numbers; only
        // the side is missing, so only the side can be what drops them.
        let suggestion = RuleSuggestion(widerThanPixels: 800, tallerThanPixels: 600, destination: "Apps")
            .grounded(in: request)

        #expect(suggestion.widerThanPixels == nil, "\(request)")
        #expect(suggestion.tallerThanPixels == nil, "\(request)")
    }

    @Test("Days, weeks and years in any form are not sizes", arguments: [
        ("narrower than 800 px from the last 3 dniach to A", 3),
        ("narrower than 800 px, 2 lata stare, do A", 2),
        ("narrower than 800 px older than 1 rok do A", 1),
        ("narrower than 800 px from this tydzień, 7 tygodni, to A", 7),
        ("narrower than 800 px and 5 yrs old to A", 5),
        ("narrower than 800 px and 45 mins long to A", 45)
    ])
    func moreUnits(request: String, number: Int) {
        let suggestion = RuleSuggestion(narrowerThanPixels: 800, shorterThanPixels: number, destination: "A")
            .grounded(in: request)

        #expect(suggestion.narrowerThanPixels == 800, "\(request)")
        #expect(suggestion.shorterThanPixels == nil, "\(request)")
    }
}
