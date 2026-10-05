import Foundation
import Testing
@testable import TidyDomain

@Suite("Rules about an image's size")
struct ImageSizeConditionTests {
    private func image(_ width: Int, _ height: Int) -> FileCandidate {
        Fixture.file("photo.png", type: Fixture.UTI.png, pixels: PixelSize(width: width, height: height))
    }

    private func matches(_ condition: FileCondition, _ file: FileCandidate) -> Bool {
        condition.evaluate(file, now: Fixture.now)
    }

    @Test("Each clause compares the side it names", arguments: [
        (FileCondition.narrowerThan(pixels: 800), true),
        (.widerThan(pixels: 800), false),
        (.shorterThan(pixels: 600), false),
        (.tallerThan(pixels: 600), true)
    ])
    func eachClauseReadsItsSide(condition: FileCondition, expected: Bool) {
        // 640 wide, 900 tall: narrower than 800, taller than 600.
        #expect(matches(condition, image(640, 900)) == expected)
    }

    /// "Lower than 800" is strictly lower, like "smaller than 10 MB": an image
    /// exactly at the limit is not under it, and one pixel less is.
    @Test("A limit is strict, on both sides of it")
    func limitsAreStrict() {
        #expect(!matches(.narrowerThan(pixels: 800), image(800, 600)))
        #expect(matches(.narrowerThan(pixels: 800), image(799, 600)))
        #expect(!matches(.widerThan(pixels: 800), image(800, 600)))
        #expect(matches(.widerThan(pixels: 800), image(801, 600)))
        #expect(!matches(.shorterThan(pixels: 600), image(800, 600)))
        #expect(matches(.shorterThan(pixels: 600), image(800, 599)))
        #expect(!matches(.tallerThan(pixels: 600), image(800, 600)))
        #expect(matches(.tallerThan(pixels: 600), image(800, 601)))
    }

    @Test("A file with no size to go on is never narrower, wider, shorter or taller than anything")
    func noSizeNeverMatches() {
        let unmeasured = [
            Fixture.file("notes.txt", type: Fixture.UTI.plainText),
            Fixture.file("photo.png", type: Fixture.UTI.png),
            Fixture.file("cloud.jpg", type: Fixture.UTI.jpeg, cloudStatus: .dataless)
        ]
        let conditions: [FileCondition] = [
            .narrowerThan(pixels: 1_000_000), .widerThan(pixels: 0),
            .shorterThan(pixels: 1_000_000), .tallerThan(pixels: 0)
        ]
        for file in unmeasured {
            for condition in conditions {
                #expect(!matches(condition, file), "\(file.name) \(condition)")
            }
        }
    }

    @Test("Smaller than 800×600 is narrower than 800 and shorter than 600, both")
    func bothSidesTogether() {
        let under = FileCondition.all([.narrowerThan(pixels: 800), .shorterThan(pixels: 600)])

        #expect(matches(under, image(640, 480)))
        #expect(!matches(under, image(640, 700)), "too tall")
        #expect(!matches(under, image(1024, 480)), "too wide")
        #expect(!matches(under, image(800, 600)), "exactly at the limit")
    }

    @Test("Either side over a limit, as any of the clauses")
    func eitherSide() {
        let large = FileCondition.any([.widerThan(pixels: 3_000), .tallerThan(pixels: 3_000)])

        #expect(matches(large, image(4_032, 1_000)))
        #expect(matches(large, image(1_000, 4_032)))
        #expect(!matches(large, image(3_000, 3_000)))
    }

    /// The size is the one displayed, so a portrait photo is taller than it is
    /// wide whatever the sensor stored. Measuring it is the scanner's job; the
    /// rule only ever sees the displayed size.
    @Test("A portrait photo is measured as it is shown")
    func portraitIsTallerThanWide() {
        let portrait = image(3_024, 4_032)

        #expect(matches(.tallerThan(pixels: 4_000), portrait))
        #expect(!matches(.widerThan(pixels: 4_000), portrait))
    }

    @Test("A zero-pixel size is a size: nothing is narrower than it, and it is narrower than one")
    func degenerateSizes() {
        #expect(matches(.narrowerThan(pixels: 1), image(0, 0)))
        #expect(!matches(.narrowerThan(pixels: 0), image(0, 0)))
        #expect(!matches(.widerThan(pixels: 0), image(0, 0)))
    }

    @Test("Only a condition that asks about size, anywhere in it, needs sizes read")
    func readsPixelSize() {
        #expect(FileCondition.narrowerThan(pixels: 800).readsPixelSize)
        #expect(FileCondition.all([.conformsToType("public.image"), .tallerThan(pixels: 10)]).readsPixelSize)
        #expect(FileCondition.any([.nameContains("x"), .not(.widerThan(pixels: 10))]).readsPixelSize)
        #expect(!FileCondition.all([.conformsToType("public.image"), .smallerThan(bytes: 1)]).readsPixelSize)
        #expect(!FileCondition.not(.nameContains("x")).readsPixelSize)
        #expect(!FileCondition.all([]).readsPixelSize)
    }

    @Test("A rule set needs sizes only when a rule that is switched on asks about one")
    func ruleSetReadsPixelSizes() {
        let sized = TidyRule(
            id: RuleID("custom.small"), name: "Small", destinationSubpath: "Small",
            condition: .narrowerThan(pixels: 800)
        )
        var off = sized
        off.isEnabled = false

        #expect(RuleSet(custom: [sized], builtIn: []).readsPixelSizes)
        #expect(!RuleSet(custom: [off], builtIn: []).readsPixelSizes)
        #expect(!RuleSet(custom: ShippedRules.all, builtIn: KindRules.defaultRules).readsPixelSizes)
        // Shadowed by a switched-off rule of the same id, it is not used either.
        #expect(!RuleSet(custom: [off], builtIn: [sized]).readsPixelSizes)
    }

    @Test("Size conditions and sizes survive a round trip through storage")
    func storage() throws {
        let condition = FileCondition.all([
            .narrowerThan(pixels: 800), .widerThan(pixels: 10),
            .shorterThan(pixels: 600), .tallerThan(pixels: 5)
        ])
        let decoded = try JSONDecoder().decode(FileCondition.self, from: JSONEncoder().encode(condition))
        #expect(decoded == condition)

        let file = image(640, 480)
        let decodedFile = try JSONDecoder().decode(FileCandidate.self, from: JSONEncoder().encode(file))
        #expect(decodedFile.pixelSize == PixelSize(width: 640, height: 480))
    }

    @Test("A file saved before sizes existed loads with none")
    func legacyCandidateHasNoSize() throws {
        let encoded = try JSONEncoder().encode(image(640, 480))
        var fields = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields.removeValue(forKey: "pixelSize")
        let legacy = try JSONSerialization.data(withJSONObject: fields)

        #expect(try JSONDecoder().decode(FileCandidate.self, from: legacy).pixelSize == nil)
    }

    @Test("Giving a file its size keeps everything else about it")
    func withPixelSize() {
        let file = Fixture.file("a.png", type: Fixture.UTI.png, tags: ["Red"], cloudStatus: .downloading)
        let sized = file.withPixelSize(PixelSize(width: 2, height: 3))

        #expect(sized.pixelSize == PixelSize(width: 2, height: 3))
        #expect(sized.withPixelSize(nil) == file)
    }

    /// Planned end to end: the thumbnails go to Miniatures, the photo stays
    /// with the images, and a picture with no size known is left to the kinds.
    @Test("The planner files small images by their size, and leaves the rest to the kinds")
    func plannedBySize() {
        let miniatures = TidyRule(
            id: RuleID("custom.miniatures"), name: "Miniatures", destinationSubpath: "Miniatures",
            condition: .all([.conformsToType("public.image"), .narrowerThan(pixels: 800), .shorterThan(pixels: 600)])
        )
        let plan = TidyPlanner().makePlan(
            candidates: [
                Fixture.file("thumb.png", type: Fixture.UTI.png, pixels: PixelSize(width: 320, height: 240)),
                Fixture.file("photo.jpg", type: Fixture.UTI.jpeg, pixels: PixelSize(width: 4_032, height: 3_024)),
                Fixture.file("unknown.png", type: Fixture.UTI.png)
            ],
            rules: RuleSet(custom: [miniatures] + KindRules.editableRules, builtIn: []),
            inventory: DestinationInventory(namesByDirectory: [:]),
            now: Fixture.now
        )

        let destinations = Dictionary(uniqueKeysWithValues: plan.allEntries.map { ($0.candidate.name, $0.destinationRelativePath) })
        #expect(destinations["thumb.png"] == "Miniatures/thumb.png")
        #expect(destinations["photo.jpg"] == "Images/photo.jpg")
        #expect(destinations["unknown.png"] == "Images/unknown.png")
    }

    // MARK: When the size is not known

    private var unsized: FileCandidate { Fixture.file("photo.png", type: Fixture.UTI.png) }

    @Test("Not narrower than a size claims no file whose size is unknown", arguments: [
        FileCondition.narrowerThan(pixels: 800), .widerThan(pixels: 800),
        .shorterThan(pixels: 600), .tallerThan(pixels: 600)
    ])
    func negatedSizeNeedsASize(clause: FileCondition) {
        #expect(!matches(.not(clause), unsized))
        #expect(!matches(.not(.not(clause)), unsized))
        // With a size, negation is the plain opposite.
        #expect(matches(.not(clause), image(800, 600)) == !matches(clause, image(800, 600)))
    }

    @Test("All of: a failing clause decides, an unknown one is not enough to match")
    func allWithUnknown() {
        let file = unsized
        #expect(!matches(.all([.nameContains("photo"), .narrowerThan(pixels: 800)]), file))
        #expect(!matches(.all([.nameContains("nope"), .narrowerThan(pixels: 800)]), file))
        // Not all of them: the name fails, so the whole is false, and its
        // negation is true — known without the size.
        #expect(matches(.not(.all([.nameContains("nope"), .narrowerThan(pixels: 800)])), file))
        // The name holds and the size is unknown: still unknown when negated.
        #expect(!matches(.not(.all([.nameContains("photo"), .narrowerThan(pixels: 800)])), file))
    }

    @Test("Any of: a holding clause decides, whatever is unknown beside it")
    func anyWithUnknown() {
        let file = unsized
        #expect(matches(.any([.nameContains("photo"), .narrowerThan(pixels: 800)]), file))
        #expect(!matches(.any([.nameContains("nope"), .narrowerThan(pixels: 800)]), file))
        #expect(!matches(.not(.any([.nameContains("photo"), .narrowerThan(pixels: 800)])), file))
        // Nothing holds and the size is unknown: unknown, so its negation does not match.
        #expect(!matches(.not(.any([.nameContains("nope"), .narrowerThan(pixels: 800)])), file))
    }

    @Test("Conditions that do not ask about size answer as they always have, negated or not")
    func otherConditionsUnchanged() {
        let file = unsized
        #expect(matches(.not(.nameContains("nope")), file))
        #expect(!matches(.not(.nameContains("photo")), file))
        #expect(matches(.all([]), file))
        #expect(!matches(.any([]), file))
        #expect(matches(.not(.any([])), file))
    }

    @Test("Three answers: yes, no, or cannot tell")
    func threeAnswers() {
        let now = Fixture.now
        #expect(FileCondition.narrowerThan(pixels: 800).answer(for: unsized, now: now) == nil)
        #expect(FileCondition.narrowerThan(pixels: 800).answer(for: image(10, 10), now: now) == true)
        #expect(FileCondition.narrowerThan(pixels: 800).answer(for: image(900, 10), now: now) == false)
        #expect(FileCondition.nameContains("photo").answer(for: unsized, now: now) == true)
        #expect(FileCondition.not(.tallerThan(pixels: 1)).answer(for: unsized, now: now) == nil)
    }

    // MARK: The examples

    @Test("Miniatures takes thumbnails smaller than 800×600, and not one exactly that size")
    func miniaturesExample() {
        var rule = ExampleRules.miniatures
        rule.isEnabled = true
        #expect(rule.matches(image(799, 599), now: Fixture.now))
        #expect(!rule.matches(image(800, 599), now: Fixture.now))
        #expect(!rule.matches(image(799, 600), now: Fixture.now))
        #expect(!rule.matches(unsized, now: Fixture.now))
    }

    /// "At least 1920×1080": the commonest wallpaper is exactly that size.
    @Test("Wallpapers takes images at least 1920×1080, exactly that size included")
    func wallpapersExample() {
        var rule = ExampleRules.wallpapers
        rule.isEnabled = true
        #expect(rule.matches(image(1_920, 1_080), now: Fixture.now))
        #expect(rule.matches(image(3_840, 2_160), now: Fixture.now))
        #expect(!rule.matches(image(1_919, 1_080), now: Fixture.now))
        #expect(!rule.matches(image(1_920, 1_079), now: Fixture.now))
        #expect(!rule.matches(unsized, now: Fixture.now))
    }
}

@Suite("The size examples, as named")
struct ImageSizeExampleNameTests {
    @Test("Wallpapers says in its name what 1919 in its sentence means")
    func wallpapersNameExplainsTheLimit() {
        #expect(ExampleRules.wallpapers.name.contains("1920×1080"))
    }
}

@Suite("Unknown sizes, through the planner and nested groups")
struct UnknownSizePlanningTests {
    private let unsized = Fixture.file("unknown.png", type: Fixture.UTI.png)
    private let small = Fixture.file("small.png", type: Fixture.UTI.png, pixels: PixelSize(width: 100, height: 100))
    private let large = Fixture.file("large.png", type: Fixture.UTI.png, pixels: PixelSize(width: 4_000, height: 3_000))

    @Test("Planned with 'not wider than 800', an unmeasured picture is left to the kinds")
    func plannerLeavesUnmeasuredToTheKinds() {
        let notWide = TidyRule(
            id: RuleID("custom.notwide"), name: "Not wide", destinationSubpath: "Not wide",
            condition: .all([.conformsToType("public.image"), .not(.widerThan(pixels: 800))])
        )
        let plan = TidyPlanner().makePlan(
            candidates: [unsized, small, large],
            rules: RuleSet(custom: [notWide] + KindRules.editableRules, builtIn: []),
            inventory: DestinationInventory(namesByDirectory: [:]),
            now: Fixture.now
        )

        let destinations = Dictionary(uniqueKeysWithValues: plan.allEntries.map { ($0.candidate.name, $0.destinationRelativePath) })
        #expect(destinations["small.png"] == "Not wide/small.png")
        #expect(destinations["large.png"] == "Images/large.png")
        #expect(destinations["unknown.png"] == "Images/unknown.png")
    }

    @Test("A known failure decides a group, however deep the unknown beside it")
    func knownFailureDecidesNested() {
        let now = Fixture.now
        // all([not(size), false]) is false whatever the size, so its negation is true.
        let condition = FileCondition.not(.all([.not(.narrowerThan(pixels: 800)), .nameContains("nope")]))
        #expect(condition.evaluate(unsized, now: now))
        // any([size, true]) is true whatever the size.
        #expect(FileCondition.any([.not(.tallerThan(pixels: 1)), .nameContains("unknown")]).evaluate(unsized, now: now))
        // With nothing known to decide it, an unknown stays unknown all the way up.
        #expect(!FileCondition.not(.any([.not(.narrowerThan(pixels: 800)), .nameContains("nope")])).evaluate(unsized, now: now))
        // Measured, the same conditions answer plainly.
        #expect(condition.evaluate(small, now: now))
        #expect(FileCondition.not(.any([.not(.narrowerThan(pixels: 800)), .nameContains("nope")])).evaluate(small, now: now))
    }
}
