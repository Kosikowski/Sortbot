import Foundation
import Testing
import TidyDomain
@testable import TidyIntelligence

@Suite("RuleSuggestion")
struct RuleSuggestionTests {
    @Test("A suggestion with no conditions is refused — it would match everything")
    func rejectsConditionlessSuggestion() {
        let suggestion = RuleSuggestion(destination: "Finance")

        #expect(!suggestion.hasAnyCondition)
        #expect(!suggestion.isUsable)
    }

    @Test("A suggestion needs somewhere to put the files")
    func rejectsMissingDestination() {
        let suggestion = RuleSuggestion(fileKind: "pdf", destination: "")

        #expect(suggestion.hasAnyCondition)
        #expect(!suggestion.isUsable)
    }

    @Test("A destination that climbs out of the folder is refused")
    func rejectsEscapingDestination() {
        let suggestion = RuleSuggestion(fileKind: "pdf", destination: "../Elsewhere")

        #expect(!suggestion.isUsable)
    }

    @Test(
        "Any single condition is enough",
        arguments: [
            RuleSuggestion(fileKind: "pdf", destination: "Finance"),
            RuleSuggestion(nameContains: "invoice", destination: "Finance"),
            RuleSuggestion(fileExtensions: ["psd"], destination: "Design"),
            RuleSuggestion(olderThanDays: 30, destination: "Archive"),
            RuleSuggestion(largerThanMegabytes: 100, destination: "Large")
        ]
    )
    func acceptsAnyCondition(suggestion: RuleSuggestion) {
        #expect(suggestion.isUsable)
    }

    @Test("An empty name fragment does not count as a condition")
    func emptyNameFragmentIsNotACondition() {
        #expect(!RuleSuggestion(nameContains: "", destination: "Finance").hasAnyCondition)
    }

    @Test(
        "Every unavailable state explains itself, and being available says nothing",
        arguments: [
            (IntelligenceAvailability.available, false),
            (.deviceNotEligible, true),
            (.notEnabled, true),
            (.modelNotReady, true),
            (.languageNotSupported(languageCode: "pl"), true),
            (.unknown, true)
        ]
    )
    func availabilityExplanations(state: IntelligenceAvailability, explains: Bool) {
        #expect((state.explanation != nil) == explains)
        #expect(state.isAvailable == (state == .available))
    }

    @Test("An unsupported language is named, not just coded")
    func languageExplanationNamesTheLanguage() throws {
        let explanation = try #require(
            IntelligenceAvailability.languageNotSupported(languageCode: "pl").explanation
        )

        // The reader is the one being told no; "isn't available in pl yet" tells
        // them nothing.
        #expect(explanation.contains("Polish"))
        #expect(!explanation.contains(" pl "))
        #expect(explanation.contains("by hand"))
    }

    @Test("An unrecognised language code is shown as-is rather than blanked out")
    func unknownCodeStillReads() {
        #expect(IntelligenceAvailability.languageName("zz-ZZ") == "zz-ZZ")
    }

    @Test("A missing language code falls back to words, never to nothing")
    func emptyCodeReads() {
        #expect(!IntelligenceAvailability.languageName("").isEmpty)
    }

    @Test("A language with no name is described in the reader's own language")
    func emptyCodeIsTranslated() {
        // The branch only runs for a genuinely empty code, so a stand-in like
        // "this language" put in place of a missing one would step over it and
        // land an English phrase inside a translated sentence.
        #expect(IntelligenceAvailability.languageName("") == "this language")

        let explanation = IntelligenceAvailability.languageNotSupported(languageCode: "").explanation
        #expect(explanation?.contains("this language") == true)
    }
}

@Suite("FoundationModelsRuleSuggester")
struct FoundationModelsRuleSuggesterTests {
    @Test("A language the model does not speak is reported, not attempted")
    func unsupportedLanguageIsReported() async {
        // Polish is not among the model's languages, so the app must fall back
        // to the manual builder rather than prompt in a language whose
        // guardrails Apple says are unreliable.
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: "pl_PL"))

        guard case .languageNotSupported = suggester.availability else {
            // If the device cannot run the model at all, that is reported first
            // and this test has nothing to say.
            #expect(!suggester.availability.isAvailable)
            return
        }

        await #expect(throws: RuleSuggestionError.self) {
            try await suggester.suggestRule(describedBy: "Faktury do Finanse")
        }
    }

    @Test("An empty description is refused without troubling the model")
    func emptyDescriptionIsRefused() async {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: "en_US"))
        guard suggester.availability.isAvailable else { return }

        await #expect(throws: RuleSuggestionError.notUnderstood) {
            try await suggester.suggestRule(describedBy: "   ")
        }
    }

    @Test("A locale with no language of its own is described in words, not by code")
    func unnamedLanguageIsDescribed() {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: ""))

        guard case let .languageNotSupported(code) = suggester.availability else {
            // The model is unavailable on this machine for a more basic reason,
            // which is reported first and leaves this case unreachable.
            #expect(!suggester.availability.isAvailable)
            return
        }

        #expect(code.isEmpty)
        #expect(suggester.availability.explanation?.contains("this language") == true)
    }

    @Test("A description longer than the model can usefully read is cut, not refused")
    func capsALongDescription() throws {
        let rambling = String(repeating: "put invoices in Finance, ", count: 200)

        let prompt = try #require(FoundationModelsRuleSuggester.promptText(from: rambling))

        #expect(prompt.count == FoundationModelsRuleSuggester.usefulDescriptionLength)
        #expect(rambling.hasPrefix(prompt))
    }

    @Test("A description short enough to read is passed on as the person wrote it")
    func keepsAShortDescription() {
        #expect(
            FoundationModelsRuleSuggester.promptText(from: "  invoices to Finance  ")
                == "invoices to Finance"
        )
    }

    @Test("A description with nothing in it never reaches the model")
    func blankDescriptionHasNothingToSend() {
        #expect(FoundationModelsRuleSuggester.promptText(from: "   \n\t ") == nil)
        #expect(FoundationModelsRuleSuggester.promptText(from: "") == nil)
    }

    @Test("The kinds offered to the model are the ones the editor can show")
    func offeredKindsMatchTheEditor() {
        // A kind the editor cannot display would produce a suggestion the user
        // could never see or change.
        #expect(FoundationModelsRuleSuggester.offeredKinds == [
            "image", "video", "audio", "pdf", "text", "archive"
        ])
    }
}

@Suite("Grounding a suggestion in the words the person used")
struct SuggestionGroundingTests {
    @Test("Keeps a name fragment the request actually contains")
    func keepsQuotedName() {
        let grounded = RuleSuggestion(nameContains: "invoice", destination: "Finance")
            .grounded(in: "put invoices older than a month in Finance")

        #expect(grounded.nameContains == "invoice")
    }

    @Test("Drops a name fragment the request never mentioned")
    func dropsInventedName() {
        let grounded = RuleSuggestion(nameContains: "notes", destination: "Large Files")
            .grounded(in: "anything bigger than 100 MB goes to Large Files")

        #expect(grounded.nameContains == nil)
    }

    @Test("Drops extensions the request never mentioned, keeping the ones it did")
    func dropsInventedExtensions() {
        let grounded = RuleSuggestion(fileExtensions: ["psd", "ai", "png"], destination: "Design")
            .grounded(in: "psd and ai files belong in Design")

        #expect(grounded.fileExtensions == ["psd", "ai"])
    }

    @Test("Normalises a leading dot and casing before matching")
    func normalisesExtensions() {
        let grounded = RuleSuggestion(fileExtensions: [".PSD", " ai "], destination: "Design")
            .grounded(in: "Move PSD and AI files to Design")

        #expect(grounded.fileExtensions == ["psd", "ai"])
    }

    @Test("Keeps a kind the request means without naming", arguments: [
        ("move screenshots into a folder called Shots", "image"),
        ("put my photos in Pictures", "image"),
        ("mp3s go to Music", "audio"),
        ("old zip archives from last year go to Archive", "archive"),
    ])
    func keepsMeantKind(request: String, kind: String) {
        let grounded = RuleSuggestion(fileKind: kind, destination: "Somewhere")
            .grounded(in: request)

        #expect(grounded.fileKind == kind)
    }

    @Test("Drops a kind the request never asked for", arguments: [
        ("anything bigger than 100 MB goes to Large Files", "text"),
        ("put invoices older than a month in Finance", "text"),
        ("psd and ai files belong in Design", "image"),
    ])
    func dropsInventedKind(request: String, kind: String) {
        let grounded = RuleSuggestion(fileKind: kind, destination: "Somewhere")
            .grounded(in: request)

        #expect(grounded.fileKind == nil)
    }

    @Test("Takes the kind on trust in a language with no vocabulary written down")
    func keepsKindWithoutVocabulary() {
        let grounded = RuleSuggestion(fileKind: "image", destination: "Bilder")
            .grounded(in: "Screenshots nach Bilder verschieben", kinds: nil)

        #expect(grounded.fileKind == "image")
    }

    @Test("A word inside a longer word does not count as saying the kind")
    func doesNotMatchWithinWords() {
        let grounded = RuleSuggestion(fileKind: "text", destination: "Docs")
            .grounded(in: "move the documentation build output to Docs")

        #expect(grounded.fileKind == nil)
    }

    @Test("Leaves numbers alone: a size is stated, not spelled")
    func keepsNumbers() {
        let grounded = RuleSuggestion(
            olderThanDays: 30,
            largerThanMegabytes: 100,
            destination: "Finance"
        ).grounded(in: "invoices older than a month and bigger than 100 MB go in Finance")

        #expect(grounded.olderThanDays == 30)
        #expect(grounded.largerThanMegabytes == 100)
    }

    @Test("A suggestion left with nothing but a destination is not usable")
    func groundingCanEmptyASuggestion() {
        let grounded = RuleSuggestion(
            nameContains: "notes",
            fileExtensions: ["txt"],
            destination: "Large Files"
        ).grounded(in: "anything bigger than 100 MB goes to Large Files")

        #expect(!grounded.hasAnyCondition)
        #expect(!grounded.isUsable)
    }

    @Test("The folder's own name is not evidence about the files going into it")
    func ignoresDestinationMention() {
        let grounded = RuleSuggestion(
            nameContains: "Large Files",
            largerThanMegabytes: 100,
            destination: "Large Files"
        ).grounded(in: "anything bigger than 100 MB goes to Large Files")

        #expect(grounded.nameContains == nil)
        #expect(grounded.largerThanMegabytes == 100)
    }

    @Test("A word said about the files survives the folder sharing it")
    func keepsWordSaidTwice() {
        let grounded = RuleSuggestion(nameContains: "invoice", destination: "Invoices")
            .grounded(in: "put invoices in a folder called Invoices")

        #expect(grounded.nameContains == "invoice")
    }

    @Test("An empty name fragment is dropped rather than kept as blank")
    func dropsBlankName() {
        let grounded = RuleSuggestion(nameContains: "   ", destination: "Finance")
            .grounded(in: "put things in Finance")

        #expect(grounded.nameContains == nil)
    }
}
