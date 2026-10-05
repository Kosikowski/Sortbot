import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// The four size clauses as the sentence builder holds them: what they read
/// as, what they save as, and what a saved rule opens back into.
@MainActor
@Suite("Clauses about an image's size")
struct ImageSizeClauseTests {
    private func editor(_ drafts: [RuleConditionDraft], destination: String = "Miniatures") -> RuleEditorViewModel {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())
        for (index, draft) in drafts.enumerated() {
            if index > 0 { editor.addCondition() }
            var placed = draft
            placed = RuleConditionDraft(
                id: editor.conditions[index].id, kind: draft.kind, text: draft.text,
                number: draft.number, fileKind: draft.fileKind, dateField: draft.dateField
            )
            // Set the kind first, so the number typed is not the starting one.
            editor.update(RuleConditionDraft(id: placed.id, kind: placed.kind, fileKind: placed.fileKind))
            editor.update(placed)
        }
        editor.destination = destination
        return editor
    }

    @Test("Smaller than 800×600 reads as the sentence a person would say")
    func sentence() {
        let editor = editor([
            RuleConditionDraft(kind: .fileKind, fileKind: .image),
            RuleConditionDraft(kind: .narrowerThan, number: 800),
            RuleConditionDraft(kind: .shorterThan, number: 600)
        ])

        #expect(editor.sentence == "Move images narrower than 800 px and shorter than 600 px to Miniatures")
    }

    @Test("Each size clause names its side and its number", arguments: [
        (RuleConditionDraft.Kind.narrowerThan, "Move files narrower than 640 px to Miniatures"),
        (.widerThan, "Move files wider than 640 px to Miniatures"),
        (.shorterThan, "Move files shorter than 640 px to Miniatures"),
        (.tallerThan, "Move files taller than 640 px to Miniatures")
    ])
    func eachClauseReads(kind: RuleConditionDraft.Kind, expected: String) {
        #expect(editor([RuleConditionDraft(kind: kind, number: 640)]).sentence == expected)
    }

    @Test("Any one side over a limit reads as alternatives")
    func eitherSide() {
        let editor = editor([
            RuleConditionDraft(kind: .widerThan, number: 3_000),
            RuleConditionDraft(kind: .tallerThan, number: 3_000)
        ], destination: "Large")
        editor.matchesAny = true

        #expect(editor.sentence == "Move files wider than 3,000 px or taller than 3,000 px to Large")
    }

    @Test("A rule saved with size clauses is the rule the editor would build")
    func saves() async throws {
        let store = RecordingSettingsStore()
        let editor = RuleEditorViewModel(store: store)
        editor.update(RuleConditionDraft(id: editor.conditions[0].id, kind: .fileKind, fileKind: .image))
        editor.addCondition()
        editor.update(RuleConditionDraft(id: editor.conditions[1].id, kind: .narrowerThan))
        editor.addCondition()
        editor.update(RuleConditionDraft(id: editor.conditions[2].id, kind: .shorterThan))
        editor.destination = "Miniatures"

        #expect(await editor.save())

        #expect(store.customRules.first?.condition == .all([
            .conformsToType("public.image"), .narrowerThan(pixels: 800), .shorterThan(pixels: 600)
        ]))
    }

    @Test("A size of nothing is not a clause, so the rule cannot match every image", arguments: [
        RuleConditionDraft.Kind.narrowerThan, .widerThan, .shorterThan, .tallerThan
    ])
    func zeroOrNegativeIsIncomplete(kind: RuleConditionDraft.Kind) {
        #expect(RuleConditionDraft(kind: kind, number: 0).makeCondition() == nil)
        #expect(RuleConditionDraft(kind: kind, number: -800).makeCondition() == nil)
        #expect(RuleConditionDraft(kind: kind, number: 1).makeCondition() != nil)
    }

    @Test("A size clause, alone or together, opens back into the clauses that made it")
    func roundTrips() throws {
        let conditions: [FileCondition] = [
            .narrowerThan(pixels: 800),
            .widerThan(pixels: 1),
            .shorterThan(pixels: 600),
            .tallerThan(pixels: 100_000),
            .all([.conformsToType("public.image"), .narrowerThan(pixels: 800), .shorterThan(pixels: 600)]),
            .any([.widerThan(pixels: 3_000), .tallerThan(pixels: 3_000)])
        ]
        for condition in conditions {
            let rule = TidyRule(id: RuleID("custom.sized"), name: "Sized", destinationSubpath: "Sized", condition: condition)
            let form = try #require(RuleRoundTrip.editableForm(for: rule), "\(condition)")
            #expect(RuleRoundTrip.condition(from: form.drafts, matchesAny: form.matchesAny) == condition)
            #expect(RuleEditorViewModel.sentence(for: rule) != nil)
        }
    }

    @Test("A size clause the builder could not have written is not offered for editing")
    func unwritableSizeIsRefused() {
        let refused: [FileCondition] = [
            .narrowerThan(pixels: 0),
            .not(.widerThan(pixels: 800)),
            .all([.narrowerThan(pixels: 800), .any([.tallerThan(pixels: 1), .widerThan(pixels: 1)])])
        ]
        for condition in refused {
            let rule = TidyRule(id: RuleID("custom.sized"), name: "Sized", destinationSubpath: "Sized", condition: condition)
            #expect(RuleRoundTrip.editableForm(for: rule) == nil, "\(condition)")
        }
    }

    /// What the clause picker does: the same clause, its kind changed and
    /// everything else carried across.
    private func pick(_ kind: RuleConditionDraft.Kind, in editor: RuleEditorViewModel) {
        var draft = editor.conditions[0]
        draft.kind = kind
        editor.update(draft)
    }

    private func type(_ number: Int, in editor: RuleEditorViewModel) {
        var draft = editor.conditions[0]
        draft.number = number
        editor.update(draft)
    }

    @Test("Picked, a width starts at 800 and a height at 600, not at thirty")
    func startingNumbers() {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())

        pick(.narrowerThan, in: editor)
        #expect(editor.conditions[0].number == 800)

        pick(.tallerThan, in: editor)
        #expect(editor.conditions[0].number == 800, "between sides, what was there is kept")

        type(1_080, in: editor)
        pick(.widerThan, in: editor)
        #expect(editor.conditions[0].number == 1_080)

        pick(.largerThan, in: editor)
        #expect(editor.conditions[0].number == 30, "out of pixels, back to thirty")

        pick(.shorterThan, in: editor)
        #expect(editor.conditions[0].number == 600)

        pick(.hasTag, in: editor)
        pick(.narrowerThan, in: editor)
        #expect(editor.conditions[0].number == 600, "pixels through a clause with no number stay pixels")

        let fresh = RuleEditorViewModel(store: RecordingSettingsStore())
        pick(.hasTag, in: fresh)
        pick(.narrowerThan, in: fresh)
        #expect(fresh.conditions[0].number == 800, "a clause that never held a size starts at one")
    }

    @Test("Days and megabytes keep what was typed between them, as before")
    func otherNumbersUnchanged() {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())

        pick(.olderThan, in: editor)
        type(90, in: editor)
        pick(.largerThan, in: editor)

        #expect(editor.conditions[0].number == 90)
    }

    /// The regression this pins: "older than 90 days" switched to a clause
    /// with no number and back used to come back at thirty.
    @Test("A detour through a clause with no number keeps the number it carried")
    func detourKeepsTheNumber() {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())

        pick(.olderThan, in: editor)
        type(90, in: editor)
        pick(.nameContains, in: editor)
        pick(.olderThan, in: editor)
        #expect(editor.conditions[0].number == 90)

        pick(.narrowerThan, in: editor)
        type(1_024, in: editor)
        pick(.hasTag, in: editor)
        pick(.tallerThan, in: editor)
        #expect(editor.conditions[0].number == 1_024, "pixels through a tag and back to pixels")
    }

    @Test("A detour still knows which unit the number was in", arguments: [
        (RuleConditionDraft.Kind.olderThan, RuleConditionDraft.Kind.narrowerThan, 800),
        (.largerThan, .shorterThan, 600),
        (.widerThan, .newerThan, 30),
        (.tallerThan, .smallerThan, 30)
    ])
    func detourChangesUnit(from: RuleConditionDraft.Kind, to: RuleConditionDraft.Kind, expected: Int) {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())

        pick(from, in: editor)
        type(77, in: editor)
        pick(.fileExtension, in: editor)
        pick(to, in: editor)

        #expect(editor.conditions[0].number == expected)
    }

    @Test("Each clause keeps its own unit, whatever its neighbours do")
    func unitsArePerClause() {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())
        editor.addCondition()
        var first = editor.conditions[0]
        first.kind = .narrowerThan
        editor.update(first)
        var second = editor.conditions[1]
        second.kind = .olderThan
        editor.update(second)

        #expect(editor.conditions.map(\.number) == [800, 30])
    }

    /// The regression the second review found: a clause that arrived holding
    /// pixels — opened from a saved rule — had no unit on record, and a
    /// detour through "name contains" brought it back as 1920 days.
    @Test("A size clause opened from a saved rule keeps its unit through a detour", arguments: [
        (FileCondition.widerThan(pixels: 1_920), RuleConditionDraft.Kind.olderThan, 30),
        (.narrowerThan(pixels: 640), .largerThan, 30),
        (.tallerThan(pixels: 1_080), .shorterThan, 1_080),
        (.olderThan(days: 90, field: .modified), .narrowerThan, 800),
        (.olderThan(days: 90, field: .modified), .newerThan, 90)
    ])
    func savedClauseKeepsItsUnit(condition: FileCondition, detourTo kind: RuleConditionDraft.Kind, expected: Int) throws {
        let rule = TidyRule(id: RuleID("custom.saved"), name: "Saved", destinationSubpath: "Saved", condition: condition)
        let editor = try #require(RuleEditorViewModel(editing: rule, store: RecordingSettingsStore()))

        pick(.nameContains, in: editor)
        pick(kind, in: editor)

        #expect(editor.conditions[0].number == expected)
    }

    @Test("A size clause Fill In wrote keeps its unit through a detour")
    func filledInClauseKeepsItsUnit() {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())
        editor.apply(RuleSuggestion(narrowerThanPixels: 640, destination: "Small"))

        pick(.hasTag, in: editor)
        pick(.olderThan, in: editor)

        #expect(editor.conditions[0].number == 30, "640 pixels are not 640 days")
    }

    @Test("A clause removed and one added in its place start afresh")
    func removedClauseIsForgotten() {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())
        pick(.narrowerThan, in: editor)
        editor.addCondition()
        editor.removeCondition(id: editor.conditions[0].id)

        var added = editor.conditions[0]
        added.kind = .olderThan
        editor.update(added)

        #expect(editor.conditions[0].number == 30)
    }

    @Test("A number given with the change of kind is the one kept")
    func explicitNumberKept() {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())

        editor.update(RuleConditionDraft(id: editor.conditions[0].id, kind: .narrowerThan, number: 320))

        #expect(editor.conditions[0].number == 320)
    }

    @Test("Only the four size clauses measure pixels, and say px")
    func pixelKinds() {
        let pixels = RuleConditionDraft.Kind.allCases.filter(\.usesPixels)

        #expect(pixels == [.narrowerThan, .widerThan, .shorterThan, .tallerThan])
        #expect(pixels.allSatisfy { $0.usesNumber && $0.unitLabel == "px" && !$0.usesDateField })
    }

    @Test("Fill In's sizes become the clauses for them, after the kind")
    func suggestionBecomesClauses() {
        let suggestion = RuleSuggestion(
            fileKind: "image", narrowerThanPixels: 800, widerThanPixels: 10,
            shorterThanPixels: 600, tallerThanPixels: 5, destination: "Miniatures"
        )

        let drafts = suggestion.conditionDrafts

        #expect(drafts.map(\.kind) == [.fileKind, .narrowerThan, .widerThan, .shorterThan, .tallerThan])
        #expect(drafts.dropFirst().map(\.number) == [800, 10, 600, 5])
    }

    @Test("Applied in the editor, smaller than 800x600 fills in its two clauses and the folder")
    func suggestionApplied() {
        let editor = RuleEditorViewModel(store: RecordingSettingsStore())

        editor.apply(RuleSuggestion(fileKind: "image", narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Miniatures"))

        #expect(editor.conditions.map(\.kind) == [.fileKind, .narrowerThan, .shorterThan])
        #expect(editor.destination == "Miniatures")
        #expect(editor.sentence == "Move images narrower than 800 px and shorter than 600 px to Miniatures")
    }
}

@Suite("Clauses about an image's size, in Polish")
struct ImageSizeClausePolishTests {
    private func polish(_ key: String, _ arguments: any CVarArg...) throws -> String {
        let bundle = try #require(
            Bundle.module.url(forResource: "pl", withExtension: "lproj").flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: template, locale: Locale(identifier: "pl"), arguments: arguments)
    }

    @Test("Each side reads in Polish, agreeing with the files it qualifies", arguments: [
        ("narrower than %lld px", "węższe niż 800 px"),
        ("wider than %lld px", "szersze niż 800 px"),
        ("shorter than %lld px", "niższe niż 800 px"),
        ("taller than %lld px", "wyższe niż 800 px")
    ])
    func sides(key: String, expected: String) throws {
        #expect(try polish(key, 800) == expected)
    }

    @Test("The clause names and the unit read in Polish", arguments: [
        ("narrower than", "węższe niż"), ("wider than", "szersze niż"),
        ("shorter than", "niższe niż"), ("taller than", "wyższe niż"), ("px", "px")
    ])
    func labels(key: String, expected: String) throws {
        #expect(try polish(key) == expected)
    }
}

@MainActor
@Suite("Fill In on picked files that have not been measured")
struct UnmeasuredSeedFillInTests {
    private func editor(files: [FileCandidate]) -> RuleEditorViewModel {
        RuleEditorViewModel(
            seed: RuleSeed.from(files, checksFirst: false),
            store: RecordingSettingsStore(),
            folderID: FolderID(),
            folderName: "Downloads"
        )
    }

    private let png = FileTypeDescriptor(identifier: "public.png", conformsTo: ["public.png", "public.image", "public.data"])

    @Test("A size the files were not measured for is left out, and the editor says why")
    func unmeasuredSaysWhy() {
        let editor = editor(files: [
            FileCandidate(relativePath: "a.png", type: png), FileCandidate(relativePath: "b.png", type: png)
        ])

        editor.apply(RuleSuggestion(narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Miniatures"))

        #expect(!editor.conditions.contains { $0.kind.usesPixels })
        #expect(editor.destination == "Miniatures")
        #expect(editor.suggestionMessage?.contains("haven't been measured") == true)
    }

    @Test("Measured files that fit take the size, with nothing to explain")
    func measuredTakeTheSize() {
        let editor = editor(files: [
            FileCandidate(relativePath: "a.png", type: png, pixelSize: PixelSize(width: 320, height: 240)),
            FileCandidate(relativePath: "b.png", type: png, pixelSize: PixelSize(width: 640, height: 480))
        ])

        editor.apply(RuleSuggestion(narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Miniatures"))

        #expect(editor.conditions.filter { $0.kind.usesPixels }.map(\.kind) == [.narrowerThan, .shorterThan])
        #expect(editor.suggestionMessage == nil)
    }

    /// Measured, and too big: the size is left out because a picked file does
    /// not fit it — the rule has to keep taking every file it was made from —
    /// which is not a measuring problem, so it is not described as one.
    @Test("Measured files that do not fit leave the size out without blaming the measuring")
    func measuredButTooBig() {
        let editor = editor(files: [
            FileCandidate(relativePath: "a.png", type: png, pixelSize: PixelSize(width: 320, height: 240)),
            FileCandidate(relativePath: "b.png", type: png, pixelSize: PixelSize(width: 4_000, height: 3_000))
        ])

        editor.apply(RuleSuggestion(narrowerThanPixels: 800, destination: "Miniatures"))

        #expect(!editor.conditions.contains { $0.kind.usesPixels })
        #expect(editor.suggestionMessage == nil)
    }

    @Test("A PDF among the picks is not an image waiting to be measured")
    func nonImagesAreNotUnmeasured() {
        let pdf = FileTypeDescriptor(identifier: "com.adobe.pdf", conformsTo: ["com.adobe.pdf", "public.data"])
        let editor = editor(files: [
            FileCandidate(relativePath: "a.png", type: png, pixelSize: PixelSize(width: 320, height: 240)),
            FileCandidate(relativePath: "doc.pdf", type: pdf)
        ])

        editor.apply(RuleSuggestion(widerThanPixels: 5_000, destination: "Huge"))

        #expect(!editor.conditions.contains { $0.kind.usesPixels })
        #expect(editor.suggestionMessage == nil, "the image was measured; it is simply too small")
    }

    @Test("Unmeasured images among other picks are still said")
    func unmeasuredAmongOthers() {
        let pdf = FileTypeDescriptor(identifier: "com.adobe.pdf", conformsTo: ["com.adobe.pdf", "public.data"])
        let editor = editor(files: [
            FileCandidate(relativePath: "a.png", type: png),
            FileCandidate(relativePath: "doc.pdf", type: pdf)
        ])

        editor.apply(RuleSuggestion(narrowerThanPixels: 800, destination: "Small"))

        #expect(editor.suggestionMessage?.contains("haven't been measured") == true)
    }

    @Test("A suggestion with no size says nothing about measuring")
    func noSizeNoMessage() {
        let editor = editor(files: [FileCandidate(relativePath: "a.png", type: png)])

        editor.apply(RuleSuggestion(destination: "Pictures"))

        #expect(editor.suggestionMessage == nil)
    }
}
